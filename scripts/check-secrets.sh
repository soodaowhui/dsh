#!/bin/bash
# 推送前必须步骤：检查将要公开的代码里有没有密钥 / 个人 / 内网信息。
#
# 用法：
#   scripts/check-secrets.sh            # 检查 git 跟踪的文件（= 会推上去的内容）
#   scripts/check-secrets.sh --staged   # 另外检查已暂存但还没提交的内容
#   scripts/check-secrets.sh --self-test # 用假密钥验证检查器本身有效
#
# 退出码：0 = 干净（可能带警告），1 = 有阻断项（pre-push 钩子会拦下推送）。
set -uo pipefail

cd "$(dirname "$0")/.." || exit 2

ALLOWLIST="scripts/secret-allowlist.txt"
findings=0
warnings=0

section() { printf '\n%s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1"; findings=$((findings + 1)); }
warn() { printf '  \033[33m!\033[0m %s\n' "$1"; warnings=$((warnings + 1)); }
ok() { printf '  \033[32m✓\033[0m %s\n' "$1"; }

filter_allowlisted() {
  if [ -f "$ALLOWLIST" ]; then
    grep -vE -f <(grep -vE '^[[:space:]]*(#|$)' "$ALLOWLIST") || true
  else
    cat
  fi
}

# scan_pattern <regex> <section title> <success text> [icase]
# 逐文件 grep（路径含空格也安全），命中行先过 allowlist，再逐条报出来。
scan_pattern() {
  local re="$1" title="$2" success="$3" icase="${4:-}"
  section "$title"
  local hit=0 output=""
  while IFS= read -r file; do
    [ -z "$file" ] && continue
    [ -f "$file" ] || continue
    local matched
    if [ "$icase" = "i" ]; then
      matched=$(grep -nE -i -- "$re" "$file" 2>/dev/null | filter_allowlisted || true)
    else
      matched=$(grep -nE -- "$re" "$file" 2>/dev/null | filter_allowlisted || true)
    fi
    [ -z "$matched" ] && continue
    while IFS= read -r line; do
      output+="${file}:${line}"$'\n'
      hit=$((hit + 1))
    done <<< "$matched"
  done <<< "$FILES"
  if [ "$hit" -gt 0 ]; then
    printf '%s' "$output" | head -20 | while IFS= read -r line; do fail "$line"; done
    findings=$((findings + hit))
  else
    ok "$success"
  fi
}

SECRET_RE='(sk-[A-Za-z0-9_-]{16,}|oc_sk_[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|xox[baprs]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})'
ASSIGN_RE='(api[_-]?key|apikey|secret|passwd|password|access[_-]?token|auth[_-]?token)[[:space:]]*[:=][[:space:]]*["'\'']([A-Za-z0-9_./+=-]{20,})["'\'']'
PERSONAL_RE='(wanghui11|@staff\.weibo\.com|/Users/[A-Za-z0-9._-]+/|weibo\.cn|10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)'
BAD_FILE_RE='(^|/)(\.env(\..*)?|id_rsa|id_ed25519|credentials|secrets?)(\.|$)|\.(pem|p12|pfx|key|keystore)$'

run_content_checks() {
  scan_pattern "$SECRET_RE" "1) 密钥 / 私钥 / JWT" "没有 sk-/ghp_/AKIA/JWT/私钥 这类字面量"
  scan_pattern "$ASSIGN_RE" "2) 写死的凭据赋值" "没有 api_key=/token=\"…\" 形式的字面量" i
  scan_pattern "$PERSONAL_RE" "3) 个人信息 / 内网地址" "没有用户名、公司邮箱、内网域名或内网 IP"
}

# ---------- 自检：检查器真的要能抓到东西 ----------
if [ "${1:-}" = "--self-test" ]; then
  tmp="$(git rev-parse --git-dir)/secret-selftest.tmp"
  cat > "$tmp" <<'SAMPLE'
const key = "sk-abcdefghijklmnopqrstuvwxyz0123456789";
const token = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop";
mail = "wanghui11@staff.weibo.com"
SAMPLE
  FILES="$tmp"
  run_content_checks
  rm -f "$tmp"
  if [ "$findings" -ge 3 ]; then
    printf '\n\033[32m自检通过：假密钥被识别（%d 项）\033[0m\n' "$findings"
    exit 0
  fi
  printf '\n\033[31m自检失败：检查器没有识别出假密钥（%d 项）\033[0m\n' "$findings"
  exit 1
fi

# ---------- 扫描范围 ----------
# 检查器自身含有规则文本和自检用的假密钥，扫自己必然命中，因此排除。
# 这几个文件改动时请人工过一眼（README 里也写了）。
SKIP_RE='^(scripts/check-secrets\.sh|scripts/secret-allowlist\.txt|scripts/install-hooks\.sh|\.githooks/)'
FILES=$(git ls-files)
if [ "${1:-}" = "--staged" ]; then
  STAGED=$(git diff --cached --name-only --diff-filter=ACM || true)
  if [ -n "$STAGED" ]; then
    FILES=$(printf '%s\n%s\n' "$FILES" "$STAGED" | awk 'NF && !seen[$0]++')
  fi
fi
skipped=$(printf '%s\n' "$FILES" | grep -cE "$SKIP_RE" || true)
FILES=$(printf '%s\n' "$FILES" | grep -vE "$SKIP_RE" || true)
[ "${skipped:-0}" -gt 0 ] && printf '（已跳过检查器自身 %s 个文件）\n' "$skipped"

run_content_checks

# ---------- 4) 不该进仓库的文件 ----------
section "4) 不该入库的文件"
bad_files=""
while IFS= read -r file; do
  [ -z "$file" ] && continue
  if printf '%s' "$file" | grep -qE "$BAD_FILE_RE"; then
    bad_files+="$file"$'\n'
  fi
done <<< "$FILES"
if [ -n "$bad_files" ]; then
  printf '%s' "$bad_files" | while IFS= read -r line; do [ -n "$line" ] && fail "敏感文件被跟踪：$line"; done
  findings=$((findings + $(printf '%s' "$bad_files" | grep -c .)))
else
  ok "没有 .env / 私钥 / 凭据文件"
fi

# ---------- 5) 提交身份（只警告：钩子改不了历史） ----------
section "5) 提交者身份（只警告）"
identities=$(git log --format='%an <%ae>' | sort -u || true)
unsafe_identity=0
while IFS= read -r who; do
  [ -z "$who" ] && continue
  email=$(printf '%s' "$who" | sed -E 's/.*<([^>]*)>/\1/')
  case "$email" in
    *users.noreply.github.com|*noreply.github.com) ;;
    *)
      warn "提交身份会公开：${who}（public 仓库建议改用 GitHub noreply 邮箱）"
      unsafe_identity=1
      ;;
  esac
done <<< "$identities"
[ "$unsafe_identity" -eq 0 ] && ok "提交身份都是 noreply 地址"

# ---------- 汇总 ----------
printf '\n────────────────────────\n'
if [ "$findings" -gt 0 ]; then
  printf '\033[31m检查未通过：%d 项需要处理\033[0m（警告 %d 项）\n' "$findings" "$warnings"
  printf '确认是误报时，把它加到 %s 再重试。\n' "$ALLOWLIST"
  exit 1
fi
printf '\033[32m检查通过\033[0m（警告 %d 项）\n' "$warnings"
exit 0
