#!/bin/sh
# -----------------------------------------------------------------------------
#  traffic-gen.sh v2 - heavy, timed traffic for PCC / failover tests
#
#  Runs many parallel downloads (and some uploads) so PCC spreads
#  connections across every WAN, and shows live throughput every 5 s.
#
#  Usage:
#    sh traffic-gen.sh                      # 15 min, 8 downloads, 2 uploads
#    sh traffic-gen.sh -t 600 -p 12 -u 4    # 10 min, 12 down, 4 up
#    sh traffic-gen.sh -u 0                 # downloads only
#    sh traffic-gen.sh -b                   # run in background (log: /tmp/traffic-gen.log)
#    sh traffic-gen.sh stop                 # stop a running test
#
#  Options:
#    -t SECONDS   duration (default 900 = 15 min)
#    -p N         parallel downloads (default 8)
#    -u N         parallel uploads   (default 2)
#    -i IFACE     interface to measure (default: the default-route interface)
#    -b           background mode
#
#  Ctrl+C stops everything in foreground mode.
# -----------------------------------------------------------------------------

DURATION=900
PARALLEL=8
UPLOAD=2
IFACE=""
BG=0

PIDFILE=/tmp/traffic-gen.pid
STOPFILE=/tmp/traffic-gen.stop
LOGFILE=/tmp/traffic-gen.log
UPFILE=/tmp/traffic-gen-upload.bin
UA="traffic-gen-curl"

DL_URLS="https://speed.cloudflare.com/__down?bytes=100000000
https://proof.ovh.net/files/100Mb.dat"
UP_URL="https://speed.cloudflare.com/__up"

# ----------------------------- stop command ----------------------------------
if [ "${1:-}" = "stop" ]; then
  touch "$STOPFILE"
  if [ -f "$PIDFILE" ]; then
    kill "$(cat "$PIDFILE")" 2>/dev/null
  fi
  command -v pkill >/dev/null 2>&1 && pkill -f "$UA" 2>/dev/null
  echo "Stop signal sent. Any running download ends within 60 s."
  exit 0
fi

# ----------------------------- options ---------------------------------------
while getopts "t:p:u:i:bh" opt; do
  case "$opt" in
    t) DURATION="$OPTARG" ;;
    p) PARALLEL="$OPTARG" ;;
    u) UPLOAD="$OPTARG" ;;
    i) IFACE="$OPTARG" ;;
    b) BG=1 ;;
    h) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Use -h for help."; exit 1 ;;
  esac
done

# ----------------------------- background mode -------------------------------
if [ "$BG" -eq 1 ]; then
  if [ -n "$IFACE" ]; then
    nohup sh "$0" -t "$DURATION" -p "$PARALLEL" -u "$UPLOAD" -i "$IFACE" >"$LOGFILE" 2>&1 &
  else
    nohup sh "$0" -t "$DURATION" -p "$PARALLEL" -u "$UPLOAD" >"$LOGFILE" 2>&1 &
  fi
  echo "Running in background for $((DURATION / 60)) min."
  echo "  Live log:  tail -f $LOGFILE"
  echo "  Stop:      sh $0 stop"
  exit 0
fi

# ----------------------------- prerequisites ---------------------------------
if ! command -v curl >/dev/null 2>&1; then
  echo "curl not found, installing..."
  apt-get update && apt-get install -y curl || { echo "Install curl first."; exit 1; }
fi

if [ -z "$IFACE" ]; then
  IFACE=$(awk '$2 == "00000000" {print $1; exit}' /proc/net/route 2>/dev/null)
  [ -z "$IFACE" ] && IFACE=eth0
fi
if [ ! -r "/sys/class/net/$IFACE/statistics/rx_bytes" ]; then
  echo "Interface $IFACE not found. Use -i <iface>."; exit 1
fi

if [ "$UPLOAD" -gt 0 ] && [ ! -s "$UPFILE" ]; then
  echo "Creating 25 MB upload file..."
  head -c 26214400 /dev/urandom > "$UPFILE"
fi

if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "Already running (PID $(cat "$PIDFILE")). Stop it with: sh $0 stop"; exit 1
fi

rm -f "$STOPFILE"
echo $$ > "$PIDFILE"
START=$(date +%s)
END=$((START + DURATION))
PIDS=""

# ----------------------------- cleanup ---------------------------------------
cleanup() {
  trap - INT TERM EXIT
  touch "$STOPFILE"
  for p in $PIDS; do kill "$p" 2>/dev/null; done
  command -v pkill >/dev/null 2>&1 && pkill -f "$UA" 2>/dev/null
  rm -f "$PIDFILE"
  echo
  echo "Traffic generator stopped."
  exit 0
}
trap cleanup INT TERM EXIT

running() {
  [ ! -f "$STOPFILE" ] && [ "$(date +%s)" -lt "$END" ]
}

# ----------------------------- workers ---------------------------------------
dl_worker() {
  n=$1
  count=$(printf '%s\n' "$DL_URLS" | wc -l)
  while running; do
    idx=$(( (n % count) + 1 ))
    url=$(printf '%s\n' "$DL_URLS" | sed -n "${idx}p")
    curl -s -A "$UA" -o /dev/null --max-time 60 "$url" || sleep 2
    n=$((n + 1))
  done
}

up_worker() {
  while running; do
    curl -s -A "$UA" -o /dev/null --max-time 60 -X POST \
      -H "Content-Type: application/octet-stream" --data-binary @"$UPFILE" "$UP_URL" || sleep 2
  done
}

i=1
while [ "$i" -le "$PARALLEL" ]; do
  dl_worker "$i" &
  PIDS="$PIDS $!"
  i=$((i + 1))
done

i=1
while [ "$i" -le "$UPLOAD" ]; do
  up_worker &
  PIDS="$PIDS $!"
  i=$((i + 1))
done

START_CLOCK=$(date +%H:%M:%S)
END_CLOCK=$(date -d "@$END" +%H:%M:%S 2>/dev/null || echo "+${DURATION}s")

echo "=================================================================================="
echo " traffic-gen  |  $PARALLEL downloads + $UPLOAD uploads  |  interface $IFACE"
echo " Start $START_CLOCK   End $END_CLOCK   Duration $((DURATION / 60)) min"
echo " Stop: Ctrl+C (foreground) or 'sh $0 stop'"
echo "=================================================================================="
printf '%-8s  %-7s  %-7s  %13s  %13s  %12s  %12s\n' \
  "TIME" "ELAPSED" "LEFT" "RX (down)" "TX (up)" "RX total" "TX total"

# ----------------------------- live monitor ----------------------------------
RX_FILE="/sys/class/net/$IFACE/statistics/rx_bytes"
TX_FILE="/sys/class/net/$IFACE/statistics/tx_bytes"
RX0=$(cat "$RX_FILE"); TX0=$(cat "$TX_FILE")
RX_START=$RX0; TX_START=$TX0
RX_PEAK=0; TX_PEAK=0

while running; do
  sleep 5
  RX1=$(cat "$RX_FILE"); TX1=$(cat "$TX_FILE")
  NOW=$(date +%s)
  DRX=$((RX1 - RX0)); DTX=$((TX1 - TX0))
  [ "$DRX" -gt "$RX_PEAK" ] && RX_PEAK=$DRX
  [ "$DTX" -gt "$TX_PEAK" ] && TX_PEAK=$DTX
  EL=$((NOW - START)); LEFT=$((END - NOW)); [ "$LEFT" -lt 0 ] && LEFT=0
  awk -v clk="$(date +%H:%M:%S)" -v el="$EL" -v left="$LEFT" -v rx="$DRX" -v tx="$DTX" \
      -v rxt=$((RX1 - RX_START)) -v txt=$((TX1 - TX_START)) 'BEGIN {
    printf "%-8s  %-7s  %-7s  %8.2f Mbps  %8.2f Mbps  %9.1f MB  %9.1f MB\n",
      clk, sprintf("%02d:%02d", el/60, el%60), sprintf("%02d:%02d", left/60, left%60),
      rx*8/5/1e6, tx*8/5/1e6, rxt/1e6, txt/1e6 }'
  RX0=$RX1; TX0=$TX1
done

RX_END=$(cat "$RX_FILE"); TX_END=$(cat "$TX_FILE")
STOP_CLOCK=$(date +%H:%M:%S)
awk -v rx=$((RX_END - RX_START)) -v tx=$((TX_END - TX_START)) -v el=$(( $(date +%s) - START )) \
    -v rxp="$RX_PEAK" -v txp="$TX_PEAK" -v s="$START_CLOCK" -v e="$STOP_CLOCK" 'BEGIN {
  if (el < 1) el = 1
  print  ""
  print  "==================================== SUMMARY ===================================="
  printf " Start %s   Stop %s   Ran %02d:%02d\n", s, e, el/60, el%60
  printf " RX (down): %9.1f MB total   avg %8.2f Mbps   peak %8.2f Mbps\n", rx/1e6, rx*8/el/1e6, rxp*8/5/1e6
  printf " TX (up)  : %9.1f MB total   avg %8.2f Mbps   peak %8.2f Mbps\n", tx/1e6, tx*8/el/1e6, txp*8/5/1e6
  print  "================================================================================="
}'