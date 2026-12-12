#!/bin/bash
# Verify every video under ROOT has a valid JPEG sidecar in the preview folder.
#   bash verify_big.sh "<ROOT>"
export LANG=en_US.UTF-8
ROOT="$1"
total=0; ok=0; miss=0; bad=0
while IFS= read -r -d '' f; do
  total=$((total+1))
  dir=$(dirname "$f")
  base=$(basename "$f")
  jpg="$dir/swipe_nas_player预览/$base.jpg"
  if [ ! -s "$jpg" ]; then
    miss=$((miss+1)); echo "MISSING $jpg"; continue
  fi
  head=$(od -An -tx1 -N3 "$jpg" | tr -d ' \n')
  if [ "$head" = "ffd8ff" ]; then
    ok=$((ok+1))
  else
    bad=$((bad+1)); echo "BAD $jpg"
  fi
done < <(find "$ROOT" -type f \( -iname '*.mp4' -o -iname '*.mkv' -o -iname '*.avi' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.ts' -o -iname '*.wmv' \) -not -path "*/swipe_nas_player预览/*" -print0 2>/dev/null)
echo "TOTAL=$total OK=$ok MISSING=$miss BAD=$bad"
