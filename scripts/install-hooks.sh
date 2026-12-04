#!/bin/bash
# 让本仓库使用 .githooks/ 里的钩子（core.hooksPath 是本地配置，不随仓库分发）。
set -euo pipefail
cd "$(dirname "$0")/.."
git config core.hooksPath .githooks
chmod +x .githooks/* scripts/check-secrets.sh
echo "已启用 pre-push 检查：git config core.hooksPath = $(git config core.hooksPath)"
