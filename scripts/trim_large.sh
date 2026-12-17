#!/bin/bash
# ============================================================
# trim_large_mp4.sh  v2
# - Ищет .mp4 > 25 МБ и обрезает с начала до ~22 МБ
# - Длительность для обрезки берётся из РЕАЛЬНЫХ пакетов,
#   а не из (возможно битого) заголовка
# - После обрезки: remux без edit list → проверка → при
#   расхождении > 5% перекодирование (гарантирует тайминг)
# - Режим --fix   : починить тайминг УЖЕ обрезанных файлов
# - Режим --force : сразу перекодировать (макс. надёжность)
# Использование:
#   ./trim_large_mp4.sh [папка]
#   ./trim_large_mp4.sh --fix [папка]
#   ./trim_large_mp4.sh --force [папка]
# ============================================================
set -u

MODE="trim"          # trim | fix | force
if [ "${1:-}" = "--fix" ];   then MODE="fix";   shift; fi
if [ "${1:-}" = "--force" ]; then MODE="force"; shift; fi
DIR="${1:-.}"

LIMIT_BYTES=25000000
TARGET_BYTES=22000000
MAX_AFTER_BYTES=23000000
TOL=0.05              # допуск расхождения длительностей, 5%
RECURSIVE=1
KEEP_BACKUP=0

for cmd in ffmpeg ffprobe find stat awk; do
  command -v "$cmd" &>/dev/null || { echo "❌ Нет $cmd"; exit 1; }
done

files=()
if [ "$RECURSIVE" -eq 1 ]; then
  while IFS= read -r -d '' f; do files+=("$f"); done \
    < <(find "$DIR" -type f -iname "*.mp4" -print0)
else
  shopt -s nullglob nocaseglob
  for f in "$DIR"/*.mp4; do files+=("$f"); done
  shopt -u nullglob nocaseglob
fi
[ ${#files[@]} -eq 0 ] && { echo "MP4 не найдены в '$DIR'"; exit 0; }

get_size() { stat -c%s "$1" 2>/dev/null || stat -f%z "$1" 2>/dev/null || echo 0; }
to_mb()    { awk -v b="${1:-0}" 'BEGIN{printf "%.2f", b/1048576}'; }

# Длительность из заголовка контейнера
fmt_dur() {
  ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$1" 2>/dev/null | awk '{printf "%.3f",$1}'
}

# РЕАЛЬНАЯ длительность: максимум(pts+duration) по пакетам видео.
# Если пакетная длительность подозрительно больше оценки
# frames/fps (дыры в таймстампах) — берём оценку по кадрам.
real_dur() {
  local f="$1" pk fe
  pk=$(ffprobe -v error -select_streams v:0 -show_entries packet=pts_time,duration_time \
       -of csv=p=0 "$f" 2>/dev/null |
       awk -F, '$1!="N/A"{d=($2=="N/A")?0:$2; e=$1+d; if(e>m)m=e} END{printf "%.3f", m}')
  [ -z "$pk" ] && pk=0
  fe=$(ffprobe -v error -select_streams v:0 -count_packets \
       -show_entries stream=nb_read_packets,avg_frame_rate -of default=nw=1:nk=1 "$f" 2>/dev/null |
       awk -F, '{split($2,r,"/"); fps=(r[2]>0)?r[1]/r[2]:r[1]; if(fps>0&&$1>0) printf "%.3f", $1/fps}')
  [ -z "$fe" ] && fe=0
  awk -v p="$pk" -v e="$fe" 'BEGIN{
    if (e>0 && p>e*1.15) printf "%.3f", e; else printf "%.3f", p}'
}

cmp_tol() { # cmp_tol a b -> 0 если в пределах TOL
  awk -v a="$1" -v b="$2" -v t="$TOL" 'BEGIN{
    d=(a>b)?a-b:b-a; ref=(b>0)?b:1; exit !(d<=ref*t || d<=1.0)}'
}

remux_clean() { # remux_clean in out : remux без edit list
  ffmpeg -v error -fflags +genpts -ignore_editlist 1 -i "$1" \
    -c copy -movflags +faststart -y "$2" 2>/dev/null
}

reencode() { # reencode in out seconds
  ffmpeg -v error -fflags +genpts -ignore_editlist 1 -i "$1" -t "$3" \
    -c:v libx264 -crf 26 -preset fast -c:a aac -b:a 128k \
    -movflags +faststart -y "$2" 2>/dev/null
}

# Приводит файл к корректному таймингу; $2 — ожидаемая длительность (0 = не знаем)
fix_timing() {
  local f="$1" expect="$2" rd fd tmp
  rd=$(real_dur "$f"); fd=$(fmt_dur "$f")
  [ "$expect" = "0" ] && expect="$rd"
  if [ "$(awk -v r="$rd" 'BEGIN{print (r>0)?1:0}')" = "1" ] && cmp_tol "$fd" "$rd" && cmp_tol "$fd" "$expect"; then
    return 0   # тайминг уже корректный
  fi
  tmp="${f%.*}.clean.mp4"
  if remux_clean "$f" "$tmp" && [ "$(get_size "$tmp")" -gt 100000 ]; then
    fd=$(fmt_dur "$tmp")
    if cmp_tol "$fd" "$rd" && cmp_tol "$fd" "$expect"; then
      mv -f "$tmp" "$f"; echo "   ✅ тайминг исправлен remux-ом (${fd} c)"; return 0
    fi
    rm -f "$tmp"
  fi
  tmp="${f%.*}.renc.mp4"
  if reencode "$f" "$tmp" "$rd" && [ "$(get_size "$tmp")" -gt 100000 ]; then
    mv -f "$tmp" "$f"; echo "   ✅ тайминг исправлен перекодированием (${rd} c)"; return 0
  fi
  rm -f "$tmp"; echo "   ❌ тайминг не исправился"; return 1
}

trim_one() {
  local file="$1" size rd keep tmp1
  size=$(get_size "$file")
  echo "✂️  $file  ($(to_mb "$size") MB)"
  rd=$(real_dur "$file")
  if [ "$(awk -v r="$rd" 'BEGIN{print (r>0)?1:0}')" != "1" ]; then
    echo "   ⚠️ не удалось измерить реальную длительность"; rd=$(fmt_dur "$file"); fi
  keep=$(awk -v d="$rd" -v s="$size" -v t="$TARGET_BYTES" \
         'BEGIN{printf "%.3f", d*(t/s)*0.95}')
  echo "   реальная длительность: ${rd} c → оставляю ${keep} c"

  if [ "$MODE" = "force" ]; then
    tmp1="${file%.*}.trim.mp4"
    reencode "$file" "$tmp1" "$keep" || { echo "   ❌ re-encode failed"; return 1; }
  else
    tmp1="${file%.*}.trim.mp4"
    ffmpeg -v error -fflags +genpts -ignore_editlist 1 -i "$file" \
      -t "$keep" -c copy -avoid_negative_ts make_zero \
      -movflags +faststart -y "$tmp1" 2>/dev/null
    if [ $? -ne 0 ] || [ "$(get_size "$tmp1")" -lt 100000 ]; then
      rm -f "$tmp1"; tmp1="${file%.*}.trim.mp4"
      reencode "$file" "$tmp1" "$keep" || { echo "   ❌ trim failed"; return 1; }
    else
      # remux без edit list, чтобы сбросить битые таймстампы/elst
      local t2="${file%.*}.clean.mp4"
      if remux_clean "$tmp1" "$t2" && [ "$(get_size "$t2")" -gt 100000 ]; then
        rm -f "$tmp1"; tmp1="$t2"
      else rm -f "$t2"; fi
    fi
  fi

  # проверка тайминга относительно ожидаемого keep
  fix_timing "$tmp1" "$keep"

  # контроль размера: при превышении дожимаем перекодированием
  local ns
  ns=$(get_size "$tmp1")
  if [ "$ns" -gt "$MAX_AFTER_BYTES" ]; then
    local k2 t3
    k2=$(awk -v k="$keep" -v m="$MAX_AFTER_BYTES" -v c="$ns" 'BEGIN{printf "%.3f", k*(m/c)*0.95}')
    t3="${file%.*}.small.mp4"
    echo "   ⚠️ $(to_mb "$ns") MB > 23 MB → перекод до ${k2} c"
    if reencode "$file" "$t3" "$k2" && [ "$(get_size "$t3")" -gt 100000 ]; then
      rm -f "$tmp1"; tmp1="$t3"; fix_timing "$tmp1" "$k2"
    else rm -f "$t3"; fi
  fi

  if [ "$KEEP_BACKUP" -eq 1 ]; then mv "$file" "${file%.*}.orig.mp4"; fi
  mv -f "$tmp1" "$file"
  echo "   ✅ готово: $(to_mb "$(get_size "$file")") MB, длительность $(fmt_dur "$file") c"
}

fix_one() {
  local f="$1" fd rd
  fd=$(fmt_dur "$f"); rd=$(real_dur "$f")
  if cmp_tol "$fd" "$rd"; then echo "⏭  $f — тайминг OK (${fd} c)"; return 0; fi
  echo "🔧  $f — заголовок ${fd} c, реально ${rd} c"
  [ "$KEEP_BACKUP" -eq 1 ] && cp "$f" "${f%.*}.bak.mp4"
  fix_timing "$f" "$rd"
}

proc=0; skip=0; fail=0
for f in "${files[@]}"; do
  sz=$(get_size "$f")
  case "$MODE" in
    fix)
      fix_one "$f" || fail=$((fail+1)); proc=$((proc+1));;
    *)
      if [ "$sz" -le "$LIMIT_BYTES" ] && [ "$MODE" != "force" ]; then
        echo "⏭  $f ($(to_mb "$sz") MB ≤ 25 MB)"; skip=$((skip+1)); continue; fi
      trim_one "$f" && proc=$((proc+1)) || fail=$((fail+1));;
  esac
  echo "------------------------------------------------------------"
done
echo "Обработано: $proc | Пропущено: $skip | Ошибок: $fail"
