#!/bin/bash
# Lấy mức dùng Antigravity (phiên 5 giờ + giới hạn tuần) qua `agy usage --json`
# rồi gửi lên Apps Script để dashboard Kindle hiển thị.
# Chạy trên Mac, launchd gọi 10 phút/lần (com.kindledashboard.claude-usage.plist).

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.npm-global/bin:/usr/bin:/bin"
DIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$DIR/claude_usage.log"
URL_FILE="$HOME/.kindle-dashboard-url"   # chứa DATA_URL (link Web app + ?token=...), chmod 600

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; tail -n 500 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; }

DATA_URL="$(cat "$URL_FILE" 2>/dev/null)"
[ -n "$DATA_URL" ] || { log "Thiếu file $URL_FILE"; exit 1; }

AGY_BIN="$(command -v agy 2>/dev/null || echo "$HOME/.local/bin/agy")"
[ -x "$AGY_BIN" ] || { log "Không tìm thấy agy CLI tại $AGY_BIN"; exit 1; }

RAW="$("$AGY_BIN" usage --json 2>/dev/null)"
if [ -z "$RAW" ]; then
  log "agy usage --json không trả dữ liệu"
  exit 1
fi

BODY="$(printf '%s' "$RAW" | python3 -c '
import json, sys

try:
    d = json.load(sys.stdin)
except Exception as e:
    sys.stderr.write(f"JSON parse error: {e}\n")
    sys.exit(1)

if d.get("status") != "SUCCESS":
    st = d.get("status")
    sys.stderr.write(f"agy status={st}\n")
    sys.exit(1)

groups = ((d.get("command") or {}).get("data") or {}).get("groups") or []
buckets = {}
for g in groups:
    for b in g.get("buckets") or []:
        bid = b.get("id")
        if bid:
            buckets[bid] = b

def to_used(b):
    if not isinstance(b, dict):
        return None
    rf = b.get("remaining_fraction")
    if rf is None:
        return None
    used = round(max(0.0, min(100.0, (1.0 - float(rf)) * 100.0)), 1)
    return {
        "utilization": used,
        "resets_at": b.get("reset_time") or None,
    }

out = {"source": "antigravity"}
mapping = [
    ("five_hour", "gemini-5h"),
    ("seven_day", "gemini-weekly"),
    ("third_party_five_hour", "3p-5h"),
    ("third_party_seven_day", "3p-weekly"),
]
for dest_key, src_id in mapping:
    item = to_used(buckets.get(src_id))
    if item is not None:
        out[dest_key] = item

if "five_hour" not in out and "seven_day" not in out:
    sys.stderr.write("Không thấy bucket quota Gemini trong kết quả agy usage\n")
    sys.exit(1)

print(json.dumps(out, ensure_ascii=False))
' 2>>"$LOG")"

if [ -z "$BODY" ]; then
  log "Chuyển đổi dữ liệu agy usage thất bại"
  exit 1
fi

POST="$(curl -s -L -m 30 -H 'Content-Type: application/json' --data "$BODY" "$DATA_URL")"
case "$POST" in
  *'"ok":true'*) log "OK (Antigravity) $(echo "$BODY" | tr -d '\n' | cut -c1-200)" ;;
  *) log "Gửi lên Apps Script lỗi: $(echo "$POST" | cut -c1-160)" ;;
esac
