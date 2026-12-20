#!/usr/bin/env bash
# Collect the container-model numbers for Table 1 (disk and idle memory). Run with the stack up and idle.
set -u
echo "== Images (disk)";        docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E '^(passcheck|postgres):'
echo "== Data volume (disk)";   docker system df -v | grep passcheck_pgdata
echo "== Idle memory";          docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}'
