#!/usr/bin/env bash
# Fixture consumer: reads the producer's JSON on stdin and prints the one value it needs.
# The rename did not touch this file, so it still asks for the old field name.
set -u
jq -er '.state'
