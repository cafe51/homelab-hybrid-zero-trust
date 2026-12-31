#!/usr/bin/env python3
"""Normalizador inteligente de nomes de arquivos de mídia (Camada 2).

Limpa prefixos de trackers, normaliza padrões de temporada/episódio (ex.: S02 E01 -> S02E01,
2x01 -> S02E01, Season 2 Episode 1 -> S02E01), resolve conflitos de qualidade (ex.: 1080p + DVDRip)
e renomeia legendas em pareamento com o vídeo — sempre preservando tags de áudio/qualidade/grupo
usadas pelos Custom Formats do Radarr/Sonarr.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

VIDEO_EXTS = {".mkv", ".mp4", ".avi", ".ts", ".m4v", ".webm"}
SUB_EXTS = {".srt", ".ass", ".ssa", ".sub", ".vtt"}

# Prefixos de sites/trackers que poluem o início do nome do arquivo
TRACKER_PREFIX_PATTERNS = [
    r"^\s*www\.[a-z0-9.-]+\.[a-z]{2,}\s*[-–—:]\s*",
    r"^\s*\[(?:www\.)?[a-z0-9.-]+\.(?:org|com|net|to|ru|tv|xyz|me|gg|cc)\]\s*[-–—:]?\s*",
    r"^\s*\[(?:TGx|EZTV|YTS|RARBG|TorrentGalaxy|UIndex)\]\s*[-–—:]?\s*",
    r"^\s*(?:COMANDO\.TO|BLUDV(?:\.COM|\.TV|\.RU)?|LAPUMiA\.Org|WOLVERDON(?:\.FILMES)?|TORRENTOOL(?:\.COM)?)\s*[-–—:]?\s*",
    r"^\s*torrentool\s+com\s+",
]


def normalize_stem(stem: str) -> str:
    """Normaliza o nome-base (sem extensão) de um arquivo de mídia de forma idempotente."""
    s = stem.strip()

    # 1. Remover prefixos de sites/trackers (em loop para prefixos empilhados)
    changed = True
    while changed:
        changed = False
        for pat in TRACKER_PREFIX_PATTERNS:
            new_s = re.sub(pat, "", s, flags=re.IGNORECASE)
            if new_s != s:
                s = new_s.strip()
                changed = True

    # 2. Normalizar padrões de intervalo de episódios com espaço/separador:
    #    "S02 E01 - E02" / "S02 E01-E02" / "S02 E01 E02" -> "S02E01-E02"
    s = re.sub(
        r"(?<![A-Za-z0-9])S(\d{1,2})[\s._-]+E(\d{1,3})\s*(?:-|to|&|\s)\s*E?(\d{1,3})(?![A-Za-z0-9])",
        lambda m: f"S{int(m.group(1)):02d}E{int(m.group(2)):02d}-E{int(m.group(3)):02d}",
        s,
        flags=re.IGNORECASE,
    )

    # 3. Normalizar "S02 E01" / "S02.E01" / "S02-E01" / "S02_E01" -> "S02E01"
    s = re.sub(
        r"(?<![A-Za-z0-9])S(\d{1,2})[\s._-]+E(\d{1,3})(?![A-Za-z0-9])",
        lambda m: f"S{int(m.group(1)):02d}E{int(m.group(2)):02d}",
        s,
        flags=re.IGNORECASE,
    )

    # 4. Normalizar "Season 2 Episode 1" / "Temporada 2 Episódio 1" -> "S02E01"
    s = re.sub(
        r"(?<![A-Za-z0-9])(?:Season|Temporada)[\s._-]*0?(\d{1,2})[\s._-]*(?:Episode|Epis[oó]dio|Ep\.?)[\s._-]*0?(\d{1,3})(?![A-Za-z0-9])",
        lambda m: f"S{int(m.group(1)):02d}E{int(m.group(2)):02d}",
        s,
        flags=re.IGNORECASE,
    )

    # 5. Normalizar "2x01" / "02x01" -> "S02E01" (evitando resoluções como 1920x1080 ou x264)
    def _replace_nxnn(m: re.Match[str]) -> str:
        season = int(m.group(1))
        episode = int(m.group(2))
        if 0 <= season <= 40 and 0 <= episode <= 99:
            return f"S{season:02d}E{episode:02d}"
        return m.group(0)

    s = re.sub(r"(?<![A-Za-z0-9])(\d{1,2})x(\d{2})(?![A-Za-z0-9])", _replace_nxnn, s)

    # 6. Resolver conflito de qualidade HD/4K + DVDRip (ex.: "(1080p Upscale - DVDRip)" -> "1080p BluRay")
    has_hd = bool(re.search(r"\b(?:720p|1080p|2160p)\b", s, flags=re.IGNORECASE))
    if has_hd and re.search(r"\bDVDRip\b", s, flags=re.IGNORECASE):
        s = re.sub(
            r"\(\s*(720p|1080p|2160p)\s+Upscale\s*[-–—]\s*DVDRip\s*\)",
            r"\1 BluRay",
            s,
            flags=re.IGNORECASE,
        )
        s = re.sub(r"[\s._-]*DVDRip\b", "", s, flags=re.IGNORECASE)

    # 7. Limpar múltiplos espaços e separadores soltos nas pontas
    s = re.sub(r"\s{2,}", " ", s)
    s = re.sub(r"\(\s*\)", "", s)
    s = s.strip(" -._")

    return s or stem


def normalize_path(target: Path, dry_run: bool = False) -> list[dict[str, str]]:
    """Normaliza vídeos e legendas pareadas em um arquivo ou diretório."""
    changes: list[dict[str, str]] = []
    if not target.exists():
        return changes

    if target.is_file():
        files = [target]
        parent_dirs = [target.parent]
    else:
        files = sorted(p for p in target.rglob("*") if p.is_file())
        parent_dirs = sorted({p.parent for p in files})

    video_files = [p for p in files if p.suffix.lower() in VIDEO_EXTS]

    # Mapear renomeações de vídeos (por diretório) para acompanhar legendas
    renamed_stems: dict[tuple[Path, str], str] = {}

    for vf in video_files:
        old_stem = vf.stem
        new_stem = normalize_stem(old_stem)
        if new_stem == old_stem:
            continue

        new_path = vf.with_name(f"{new_stem}{vf.suffix}")
        if new_path.exists() and new_path != vf:
            continue

        if not dry_run:
            vf.rename(new_path)
        renamed_stems[(vf.parent, old_stem)] = new_stem
        changes.append({"from": str(vf), "to": str(new_path), "kind": "video"})

    # Atualizar legendas correspondentes
    for pdir in parent_dirs:
        if not pdir.exists():
            continue
        for sf in sorted(p for p in pdir.iterdir() if p.is_file() and p.suffix.lower() in SUB_EXTS):
            # Verifica se a legenda começa com algum old_stem renomeado neste diretório
            matched = False
            for (d, old_stem), new_stem in renamed_stems.items():
                if d != pdir:
                    continue
                if sf.stem == old_stem or sf.stem.startswith(old_stem + "."):
                    suffix_rest = sf.stem[len(old_stem):]
                    new_sub = sf.with_name(f"{new_stem}{suffix_rest}{sf.suffix}")
                    if new_sub.exists() and new_sub != sf:
                        break
                    if not dry_run:
                        sf.rename(new_sub)
                    changes.append({"from": str(sf), "to": str(new_sub), "kind": "subtitle"})
                    matched = True
                    break
            if not matched:
                # Também normalizar legendas soltas que não parearam exatamente
                old_stem = sf.stem
                # Preservar tag de idioma no final (ex.: .pt-BR, .eng, .en, .spa)
                m_lang = re.search(r"(\.(?:pt-BR|pt|por|en|eng|es|spa|fr|fre|ru|rus|forced|sdh))+$", old_stem, re.IGNORECASE)
                lang_part = m_lang.group(0) if m_lang else ""
                base_part = old_stem[: len(old_stem) - len(lang_part)] if lang_part else old_stem
                new_base = normalize_stem(base_part)
                new_stem = f"{new_base}{lang_part}"
                if new_stem != old_stem:
                    new_sub = sf.with_name(f"{new_stem}{sf.suffix}")
                    if not (new_sub.exists() and new_sub != sf):
                        if not dry_run:
                            sf.rename(new_sub)
                        changes.append({"from": str(sf), "to": str(new_sub), "kind": "subtitle"})

    return changes


def main() -> int:
    parser = argparse.ArgumentParser(description="Normaliza nomes de arquivos de mídia para Sonarr/Radarr.")
    parser.add_argument("path", help="Arquivo ou pasta de mídia a normalizar")
    parser.add_argument("--dry-run", action="store_true", help="Apenas mostra o que seria renomeado")
    parser.add_argument("--json", action="store_true", help="Imprime alterações em JSON")
    args = parser.parse_args()

    changes = normalize_path(Path(args.path), dry_run=args.dry_run)
    if args.json:
        print(json.dumps(changes, ensure_ascii=False, indent=2))
    else:
        for ch in changes:
            print(f"[{ch['kind']}] {os.path.basename(ch['from'])} -> {os.path.basename(ch['to'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
