#!/bin/sh
printf '\033c\033]0;%s\a' Undertale PvP Arena
base_path="$(dirname "$(realpath "$0")")"
"$base_path/Undertale PvP Arena.x86_64" "$@"
