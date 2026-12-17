#!/usr/bin/env bash
# Fixture producer: prints one JSON object on stdout for a consumer to read.
# This directory holds it twice, before and after one field rename; nothing else differs.
set -u
printf '{"status": "%s"}\n' "${1:-ready}"
