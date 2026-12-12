#!/bin/sh
set -eu
config=$1
# Validate the two literal ASCII arrays without logging their values.
if ! LC_ALL=C awk -F '"' '
    /static[[:space:]]+let[[:space:]]+(portalKey|yktKey)[[:space:]]*=/ {
        k = $1 ~ /portalKey/ ? "portal" : "card"
        if ($1 !~ /=[[:space:]]*Array\($/ || $3 !~ /^\.utf8\)/ ||
            length($2) != 16 || $2 ~ /[^ -~]/) exit 1
        rest = $2
        while (substr(rest, 1, 1) == substr($2, 1, 1)) rest = substr(rest, 2)
        if (!length(rest)) exit 1
        seen[k]++
    }
    END { if (seen["portal"] != 1 || seen["card"] != 1) exit 1 }
' "$config"; then
    echo "error: Release 配置缺失、格式异常或仍为占位值，请检查本机 Secrets.swift。" >&2
    exit 1
fi
