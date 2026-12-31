#!/usr/bin/env python3
"""Porteiro Inteligente de Pré-Importação Blackhole (Camada 3).

Monitora /home/ubuntu/GoogleDrive/Blackhole/Staging_Import, normaliza nomes via
normalize_media.py, valida cada arquivo contra a API /api/v3/manualimport do
Radarr/Sonarr usando os IDs exatos (tmdb_id/tvdb_id) salvos em .homelab_meta.json,
executa o ManualImport via API (Move) apenas para os vídeos reconhecidos e preserva
qualquer arquivo não reconhecido/bônus em Blackhole/Revisao_Manual (impedindo que
o Blackhole nativo jogue episódios ou filmes bônus na Lixeira do Google Drive).
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import re
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

from normalize_media import VIDEO_EXTS, normalize_path

LOG_FORMAT = "%(asctime)s [%(levelname)s] %(message)s"
logging.basicConfig(level=logging.INFO, format=LOG_FORMAT)
log = logging.getLogger("blackhole-gatekeeper")

STAGING_DIR = Path(os.environ.get("GATEKEEPER_STAGING_DIR", "/home/ubuntu/GoogleDrive/Blackhole/Staging_Import"))
REVIEW_DIR = Path(os.environ.get("GATEKEEPER_REVIEW_DIR", "/home/ubuntu/GoogleDrive/Blackhole/Revisao_Manual"))
RADARR_URL = os.environ.get("RADARR_URL", "http://100.101.245.114:7878").rstrip("/")
SONARR_URL = os.environ.get("SONARR_URL", "http://100.101.245.114:8989").rstrip("/")
RADARR_CONFIG = Path(os.environ.get("RADARR_CONFIG_XML", "/home/ubuntu/configs/radarr/config.xml"))
SONARR_CONFIG = Path(os.environ.get("SONARR_CONFIG_XML", "/home/ubuntu/configs/sonarr/config.xml"))

POLL_INTERVAL = int(os.environ.get("GATEKEEPER_POLL_INTERVAL", "20"))
MIN_STABLE_AGE = int(os.environ.get("GATEKEEPER_MIN_STABLE_AGE", "15"))
SAMPLE_MAX_BYTES = 150 * 1024 * 1024

TV_PATTERN = re.compile(
    r"(?:(?<![A-Za-z0-9])S\d{1,2}[\s._-]*E\d{1,3}(?![A-Za-z0-9])|(?<![A-Za-z0-9])Season[\s._-]*\d+(?![A-Za-z0-9])|(?<![A-Za-z0-9])S\d{2}(?![A-Za-z0-9]))",
    re.IGNORECASE,
)

# Rejeições de Radarr que são seguras de ignorar quando já temos o movieId exato via tmdb_id
RADARR_IGNORES_WITH_EXACT_ID = (
    "unknown movie",
    "movie title mismatch",
    "unable to parse",
)


def read_api_key(config_xml: Path, env_var: str) -> str:
    env_val = os.environ.get(env_var, "").strip()
    if env_val:
        return env_val
    tree = ET.parse(config_xml)
    node = tree.find("ApiKey")
    if node is None or not node.text:
        raise RuntimeError(f"ApiKey não encontrada em {config_xml}")
    return node.text.strip()


class ArrClient:
    def __init__(self, name: str, base_url: str, api_key: str) -> None:
        self.name = name
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key

    def request(self, path: str, method: str = "GET", data: Any = None, timeout: int = 30) -> tuple[int, Any]:
        headers = {"X-Api-Key": self.api_key}
        body = None
        if data is not None:
            headers["Content-Type"] = "application/json"
            body = json.dumps(data).encode("utf-8")
        req = urllib.request.Request(f"{self.base_url}{path}", data=body, method=method, headers=headers)
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8")
            return resp.status, (json.loads(raw) if raw else None)

    def wait_command(self, cmd_id: int, timeout_sec: int = 180) -> dict[str, Any]:
        deadline = time.time() + timeout_sec
        last: dict[str, Any] = {}
        while time.time() < deadline:
            _, last = self.request(f"/api/v3/command/{cmd_id}")
            status = (last.get("status") or "").lower()
            if status in ("completed", "failed", "aborted", "cancelled"):
                return last
            time.sleep(2)
        return last


def list_real_videos(folder: Path) -> list[Path]:
    videos: list[Path] = []
    if not folder.exists():
        return videos
    for p in sorted(folder.rglob("*")):
        if not p.is_file() or p.suffix.lower() not in VIDEO_EXTS:
            continue
        try:
            size = p.stat().st_size
        except OSError:
            continue
        if "sample" in p.name.lower() and size < SAMPLE_MAX_BYTES:
            continue
        videos.append(p)
    return videos


def folder_is_stable(entry: Path) -> bool:
    now = time.time()
    try:
        latest_mtime = entry.stat().st_mtime
        if entry.is_dir():
            for p in entry.rglob("*"):
                try:
                    mt = p.stat().st_mtime
                    if mt > latest_mtime:
                        latest_mtime = mt
                except OSError:
                    continue
        return (now - latest_mtime) >= MIN_STABLE_AGE
    except OSError:
        return False


def move_to_review(folder: Path, reasons: list[str]) -> Path:
    REVIEW_DIR.mkdir(parents=True, exist_ok=True)
    report_path = folder / "GATEKEEPER_REPORT.txt"
    report_lines = [
        f"Data: {time.strftime('%Y-%m-%d %H:%M:%S')}",
        f"Pasta: {folder.name}",
        "",
        "Motivo(s) da retenção para revisão manual (nenhum vídeo foi descartado):",
        *[f"- {r}" for r in reasons],
        "",
        "Vídeos preservados nesta pasta:",
        *[f"- {v.relative_to(folder)}" for v in list_real_videos(folder)],
        "",
    ]
    report_path.write_text("\n".join(report_lines), encoding="utf-8")

    dest = REVIEW_DIR / folder.name
    if dest.exists():
        dest = REVIEW_DIR / f"{folder.name}_{int(time.time())}"
    shutil.move(str(folder), str(dest))
    log.warning("Movido para Revisao_Manual: %s (%d motivos)", dest.name, len(reasons))
    return dest


def rejection_reasons(item: dict[str, Any]) -> list[str]:
    out = []
    for r in item.get("rejections") or []:
        if isinstance(r, dict):
            msg = r.get("reason") or r.get("message") or str(r)
        else:
            msg = str(r)
        out.append(msg.strip())
    return out


def resolve_radarr_movie(radarr: ArrClient, tmdb_id: str) -> dict[str, Any] | None:
    if not tmdb_id or not tmdb_id.isdigit():
        return None
    _, movies = radarr.request("/api/v3/movie")
    tid = int(tmdb_id)
    for m in movies:
        if m.get("tmdbId") == tid:
            return m
    return None


def resolve_sonarr_series(sonarr: ArrClient, tvdb_id: str, tmdb_id: str) -> dict[str, Any] | None:
    _, series_list = sonarr.request("/api/v3/series")
    if tvdb_id and tvdb_id.isdigit():
        tvid = int(tvdb_id)
        for s in series_list:
            if s.get("tvdbId") == tvid:
                return s
    if tmdb_id and tmdb_id.isdigit():
        tmid = int(tmdb_id)
        for s in series_list:
            if s.get("tmdbId") == tmid:
                return s
    return None


def detect_media_kind(
    folder: Path,
    meta: dict[str, Any],
    radarr: ArrClient,
    sonarr: ArrClient,
) -> tuple[str, dict[str, Any] | None]:
    tvdb_id = str(meta.get("tvdb_id") or "").strip()
    tmdb_id = str(meta.get("tmdb_id") or "").strip()

    # 1. TVDB ID presente -> sempre Sonarr
    if tvdb_id:
        series = resolve_sonarr_series(sonarr, tvdb_id, tmdb_id)
        return "tv", series

    # 2. TMDB ID presente (sem TVDB) -> verifica Radarr primeiro, depois Sonarr
    if tmdb_id:
        movie = resolve_radarr_movie(radarr, tmdb_id)
        if movie:
            return "movie", movie
        series = resolve_sonarr_series(sonarr, "", tmdb_id)
        if series:
            return "tv", series

    # 3. Heurística pelo nome da pasta e dos vídeos
    names = [folder.name] + [v.name for v in list_real_videos(folder)]
    if any(TV_PATTERN.search(n) for n in names):
        return "tv", None
    return "movie", None


def is_inside_folder(path_str: str, folder: Path) -> bool:
    if not path_str:
        return False
    try:
        return Path(path_str).resolve().is_relative_to(folder.resolve())
    except OSError:
        return False


def process_sonarr(folder: Path, series: dict[str, Any] | None, sonarr: ArrClient) -> None:
    # NÃO passar seriesId no GET /api/v3/manualimport: no Sonarr v4, seriesId faz
    # a API ignorar `folder` e escanear a pasta da biblioteca da série em vez do staging!
    params = {"folder": str(folder), "filterExistingFiles": "true"}
    query = urllib.parse.urlencode(params)
    _, items = sonarr.request(f"/api/v3/manualimport?{query}", timeout=60)

    # Cache opcional de episódios da série conhecida (via tvdb_id) para fallback quando
    # o nome do arquivo é estrangeiro (ex.: "Unknown Series") mas possui SxxEyy válido.
    ep_map: dict[tuple[int, int], int] = {}
    if series:
        _, s_eps = sonarr.request(f"/api/v3/episode?seriesId={series['id']}", timeout=30)
        for ep in s_eps or []:
            ep_map[(ep.get("seasonNumber", -1), ep.get("episodeNumber", -1))] = ep["id"]

    import_files: list[dict[str, Any]] = []
    skipped_reasons: list[str] = []

    for item in items or []:
        path_str = item.get("path") or ""
        if not is_inside_folder(path_str, folder):
            log.warning("Ignorando path fora do staging no Sonarr manualimport: %s", path_str)
            continue

        fname = os.path.basename(path_str)
        rejs = rejection_reasons(item)
        item_series = item.get("series") or series
        eps = item.get("episodes") or []
        ep_ids = [e["id"] for e in eps]

        # Fallback por tvdb_id: se o Sonarr retornou apenas "Unknown Series", mas o
        # arquivo tem SxxEyy explícito e temos o seriesId exato do sidecar, mapear direto!
        if series and not ep_ids:
            only_unknown_series = bool(rejs) and all("unknown series" in r.lower() for r in rejs)
            if only_unknown_series or not rejs:
                m_se = re.search(r"(?<![A-Za-z0-9])S(\d{1,2})E(\d{1,3})(?:-E?(\d{1,3}))?(?![A-Za-z0-9])", fname, re.IGNORECASE)
                if m_se:
                    sn = int(m_se.group(1))
                    e1 = int(m_se.group(2))
                    e2 = int(m_se.group(3)) if m_se.group(3) else e1
                    matched_ids = [ep_map[(sn, en)] for en in range(e1, e2 + 1) if (sn, en) in ep_map]
                    if matched_ids:
                        ep_ids = matched_ids
                        item_series = series
                        rejs = []

        if item_series and ep_ids and not rejs:
            import_files.append(
                {
                    "path": path_str,
                    "folderName": item.get("folderName") or folder.name,
                    "seriesId": item_series["id"],
                    "episodeIds": ep_ids,
                    "quality": item["quality"],
                    "languages": item.get("languages") or [{"id": 1, "name": "English"}],
                    "releaseGroup": item.get("releaseGroup") or "",
                    "indexerFlags": item.get("indexerFlags", 0),
                    "releaseType": item.get("releaseType", "unknown"),
                }
            )
        else:
            reason_txt = "; ".join(rejs) if rejs else "Sem série/episódio reconhecido pelo Sonarr"
            skipped_reasons.append(f"{fname}: {reason_txt}")

    if import_files:
        log.info(
            "Sonarr ManualImport (%s): importando %d arquivo(s) de %s",
            series["title"] if series else "auto",
            len(import_files),
            folder.name,
        )
        _, cmd = sonarr.request(
            "/api/v3/command",
            method="POST",
            data={"name": "ManualImport", "files": import_files, "importMode": "Move"},
            timeout=60,
        )
        res = sonarr.wait_command(cmd["id"], timeout_sec=180)
        log.info("Sonarr ManualImport cmd=%s status=%s", cmd["id"], res.get("status"))
        if (res.get("status") or "").lower() != "completed":
            skipped_reasons.append(f"Comando Sonarr ManualImport terminou com status={res.get('status')}: {res.get('message')}")

    # Verificar se ainda restam vídeos na pasta
    remaining = list_real_videos(folder)
    if not remaining:
        shutil.rmtree(folder, ignore_errors=True)
        log.info("Sonarr concluiu 100%% de %s; pasta temporária limpa.", folder.name)
    else:
        if not skipped_reasons:
            skipped_reasons.append("Restaram arquivos de vídeo não importados após o ManualImport.")
        move_to_review(folder, skipped_reasons)


def process_radarr(folder: Path, movie: dict[str, Any] | None, radarr: ArrClient) -> None:
    params = {"folder": str(folder), "filterExistingFiles": "true"}
    query = urllib.parse.urlencode(params)
    _, items = radarr.request(f"/api/v3/manualimport?{query}", timeout=60)

    import_files: list[dict[str, Any]] = []
    skipped_reasons: list[str] = []

    for item in items or []:
        path_str = item.get("path") or ""
        if not is_inside_folder(path_str, folder):
            log.warning("Ignorando path fora do staging no Radarr manualimport: %s", path_str)
            continue
        fname = os.path.basename(path_str)
        rejs = rejection_reasons(item)
        target_movie = movie or item.get("movie")

        if movie:
            blocking = [
                r for r in rejs
                if not any(ign in r.lower() for ign in RADARR_IGNORES_WITH_EXACT_ID)
            ]
        else:
            blocking = rejs

        if target_movie and not blocking:
            import_files.append(
                {
                    "path": path_str,
                    "folderName": item.get("folderName") or folder.name,
                    "movieId": target_movie["id"],
                    "quality": item["quality"],
                    "languages": item.get("languages") or [{"id": 1, "name": "English"}],
                    "releaseGroup": item.get("releaseGroup") or "",
                    "indexerFlags": item.get("indexerFlags", 0),
                }
            )
        else:
            reason_txt = "; ".join(blocking or rejs) if (blocking or rejs) else "Filme não reconhecido pelo Radarr"
            skipped_reasons.append(f"{fname}: {reason_txt}")

    # Se houver mais de um vídeo elegível no mesmo filme, importar apenas o maior (evita importar extras como filme)
    if len(import_files) > 1:
        import_files.sort(key=lambda x: Path(x["path"]).stat().st_size if Path(x["path"]).exists() else 0, reverse=True)
        for extra in import_files[1:]:
            skipped_reasons.append(f"{os.path.basename(extra['path'])}: Vídeo adicional em pasta de filme (preservado para revisão)")
        import_files = import_files[:1]

    if import_files:
        log.info(
            "Radarr ManualImport (%s): importando %s",
            movie["title"] if movie else "auto",
            os.path.basename(import_files[0]["path"]),
        )
        _, cmd = radarr.request(
            "/api/v3/command",
            method="POST",
            data={"name": "ManualImport", "files": import_files, "importMode": "Move"},
            timeout=60,
        )
        res = radarr.wait_command(cmd["id"], timeout_sec=120)
        log.info("Radarr ManualImport cmd=%s status=%s", cmd["id"], res.get("status"))
        if (res.get("status") or "").lower() != "completed":
            skipped_reasons.append(f"Comando Radarr ManualImport terminou com status={res.get('status')}: {res.get('message')}")

    remaining = list_real_videos(folder)
    if not remaining:
        shutil.rmtree(folder, ignore_errors=True)
        log.info("Radarr concluiu 100%% de %s; pasta temporária limpa.", folder.name)
    else:
        if not skipped_reasons:
            skipped_reasons.append("Restaram arquivos de vídeo não importados após o ManualImport.")
        move_to_review(folder, skipped_reasons)


def process_entry(entry: Path, radarr: ArrClient, sonarr: ArrClient) -> None:
    if entry.name.startswith("."):
        return
    if not folder_is_stable(entry):
        return

    # Se um arquivo solto foi colocado diretamente em Staging_Import, embrulhar em pasta própria
    if entry.is_file():
        if entry.suffix.lower() not in VIDEO_EXTS:
            return
        wrapper = STAGING_DIR / entry.stem
        wrapper.mkdir(exist_ok=True)
        shutil.move(str(entry), str(wrapper / entry.name))
        entry = wrapper

    log.info("Processando staging: %s", entry.name)

    meta: dict[str, Any] = {}
    meta_file = entry / ".homelab_meta.json"
    if meta_file.is_file():
        try:
            meta = json.loads(meta_file.read_text(encoding="utf-8"))
        except Exception as exc:
            log.warning("Falha ao ler %s: %s", meta_file, exc)

    # Normalização idempotente (Camada 2 também garantida na VPS)
    changes = normalize_path(entry)
    if changes:
        log.info("Normalizados %d arquivo(s) em %s", len(changes), entry.name)

    videos = list_real_videos(entry)
    if not videos:
        log.info("Nenhum vídeo real em %s; removendo pasta vazia/lixo.", entry.name)
        shutil.rmtree(entry, ignore_errors=True)
        return

    kind, matched = detect_media_kind(entry, meta, radarr, sonarr)
    log.info(
        "Classificação para %s: kind=%s, matched=%s (tmdb=%s, tvdb=%s)",
        entry.name,
        kind,
        matched.get("title") if matched else None,
        meta.get("tmdb_id"),
        meta.get("tvdb_id"),
    )

    if kind == "tv":
        process_sonarr(entry, matched, sonarr)
    else:
        process_radarr(entry, matched, radarr)


MAX_RETRIES = int(os.environ.get("GATEKEEPER_MAX_RETRIES", "5"))
_fail_counts: dict[str, int] = {}


def run_once(radarr: ArrClient, sonarr: ArrClient) -> None:
    if not STAGING_DIR.is_dir():
        return
    for entry in sorted(STAGING_DIR.iterdir()):
        key = entry.name
        try:
            process_entry(entry, radarr, sonarr)
            _fail_counts.pop(key, None)
        except urllib.error.URLError as exc:
            # Erro transitório de rede / container reiniciando: mantém em Staging_Import para tentar depois
            log.warning("Erro transitório de API ao processar %s: %s (tentará novamente)", key, exc)
        except Exception as exc:
            _fail_counts[key] = _fail_counts.get(key, 0) + 1
            log.exception("Erro ao processar %s (tentativa %d/%d): %s", key, _fail_counts[key], MAX_RETRIES, exc)
            if _fail_counts[key] >= MAX_RETRIES and entry.exists():
                _fail_counts.pop(key, None)
                if entry.is_dir():
                    move_to_review(entry, [f"Falhou {MAX_RETRIES} vezes consecutivas no Gatekeeper: {exc}"])


def main() -> int:
    parser = argparse.ArgumentParser(description="Porteiro Inteligente Blackhole (Camada 3)")
    parser.add_argument("--once", action="store_true", help="Executa apenas um ciclo e sai")
    args = parser.parse_args()

    STAGING_DIR.mkdir(parents=True, exist_ok=True)
    REVIEW_DIR.mkdir(parents=True, exist_ok=True)

    rkey = read_api_key(RADARR_CONFIG, "RADARR_API_KEY")
    skey = read_api_key(SONARR_CONFIG, "SONARR_API_KEY")
    radarr = ArrClient("Radarr", RADARR_URL, rkey)
    sonarr = ArrClient("Sonarr", SONARR_URL, skey)

    log.info("Gatekeeper iniciado | staging=%s | review=%s | poll=%ds", STAGING_DIR, REVIEW_DIR, POLL_INTERVAL)

    if args.once:
        run_once(radarr, sonarr)
        return 0

    while True:
        run_once(radarr, sonarr)
        time.sleep(POLL_INTERVAL)


if __name__ == "__main__":
    sys.exit(main())
