#!/bin/bash
BLACKHOLE_DIR="${BLACKHOLE_DIR:-/home/ubuntu/GoogleDrive/Blackhole/Fila_Downloads}"

sanitize() {
    printf '%s' "$1" \
        | tr -d '\r\n' \
        | sed 's/[[:space:]]*:[[:space:]]*/ - /g; s/[\/\\*?"<>|]/ /g; s/[[:space:]][[:space:]]*/ /g; s/^[[:space:]]*//; s/[[:space:]]*$//'
}

if [ -n "$sonarr_release_title" ]; then
    if [ -n "$sonarr_series_tvdbid" ]; then
        echo "$sonarr_series_tvdbid" > "$BLACKHOLE_DIR/$sonarr_release_title.tvdb.txt"
    fi
    if [ -n "$sonarr_series_tmdbid" ]; then
        echo "$sonarr_series_tmdbid" > "$BLACKHOLE_DIR/$sonarr_release_title.tmdb.txt"
    fi

    TARGET_TITLE=""
    CLEAN_SERIES=$(sanitize "$sonarr_series_title")
    CLEAN_QUALITY=$(sanitize "$sonarr_release_quality")
    CLEAN_GROUP=$(sanitize "$sonarr_release_releasegroup")

    if [ -n "$CLEAN_SERIES" ] && [[ "$sonarr_release_seasonnumber" =~ ^[0-9]+$ ]]; then
        S_NUM=$((10#$sonarr_release_seasonnumber))
        S_PAD=$(printf "%02d" "$S_NUM")
        EP_PART=""

        if [ -n "$sonarr_release_episodenumbers" ]; then
            EP_RAW="${sonarr_release_episodenumbers// /}"
            IFS=',' read -ra EPS <<< "$EP_RAW"
            if [ "${#EPS[@]}" -eq 1 ] && [[ "${EPS[0]}" =~ ^[0-9]+$ ]]; then
                E1_PAD=$(printf "%02d" "$((10#${EPS[0]}))")
                EP_PART="S${S_PAD}E${E1_PAD}"
            elif [ "${#EPS[@]}" -eq 2 ] && [[ "${EPS[0]}" =~ ^[0-9]+$ ]] && [[ "${EPS[1]}" =~ ^[0-9]+$ ]]; then
                E1_PAD=$(printf "%02d" "$((10#${EPS[0]}))")
                E2_PAD=$(printf "%02d" "$((10#${EPS[1]}))")
                EP_PART="S${S_PAD}E${E1_PAD}-E${E2_PAD}"
            elif [ "${#EPS[@]}" -ge 3 ]; then
                EP_PART="Season ${S_NUM} S${S_PAD}"
            fi
        else
            EP_PART="Season ${S_NUM} S${S_PAD}"
        fi

        if [ -n "$EP_PART" ]; then
            TARGET_TITLE="${CLEAN_SERIES} - ${EP_PART}"
            if [ -n "$CLEAN_QUALITY" ] && [ "$CLEAN_QUALITY" != "Unknown" ]; then
                TARGET_TITLE="${TARGET_TITLE} [${CLEAN_QUALITY}]"
            fi
            if [ -n "$CLEAN_GROUP" ]; then
                TARGET_TITLE="${TARGET_TITLE}-${CLEAN_GROUP}"
            fi
        fi
    fi

    # Fallback: usar o próprio release_title sanitizado (nunca apenas o nome da série)
    if [ -z "$TARGET_TITLE" ]; then
        TARGET_TITLE=$(sanitize "$sonarr_release_title")
    fi

    if [ -n "$TARGET_TITLE" ]; then
        echo "$TARGET_TITLE" > "$BLACKHOLE_DIR/$sonarr_release_title.title.txt"
    fi
fi
