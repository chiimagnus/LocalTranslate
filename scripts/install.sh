#!/usr/bin/env bash
set -euo pipefail

root="$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
data="$HOME/.local/share/local-translate"
runtime="$data/runtime"
bin="$HOME/.local/bin"
launcher="$bin/local-translate"
marker="# Managed by LocalTranslate"
paths=("$runtime" "$launcher")
targets=()
workdirs=("" "")
published_ids=("" "")
publishing=0
locked=0
acquiring=0
pending_signal=0
lock=""

if (( $# )); then
  echo "Usage: make install" >&2
  exit 2
fi

exists() { [[ -e "$1" || -L "$1" ]]; }

move_into() {
  mv -n "$1" "$2/" && ! exists "$1"
}

publish_into() {
  if [[ ! -L "$1" && -d "$1" ]]; then
    move_into "$1" "$2"
  else
    ln -P "$1" "$2/"
  fi
}

file_identity() { stat -f '%d:%i' "$1"; }

retract() {
  local target="$1" work="$2" expected="$3" current staged="$2/${1##*/}"
  exists "$target" || return 0
  current="$(file_identity "$target" 2>/dev/null)" || return 1
  if [[ "$current" != "$expected" ]]; then
    exists "$staged"
  elif exists "$staged"; then
    rm -f "$target"
  else
    move_into "$target" "$work"
  fi
}

check_target() {
  local target="$1" candidate="$2"
  exists "$candidate" || return 0
  if [[ "$target" == "${targets[1]}" ]]; then
    if [[ -L "$candidate" || ! -f "$candidate" ]] || ! grep -Fxq "$marker" "$candidate"; then
      echo "Refusing to overwrite an unrelated command: $target" >&2
      exit 1
    fi
  elif [[ ! -L "$candidate" && ! -d "$candidate" ]]; then
    echo "Refusing to overwrite an unrelated file: $target" >&2
    exit 1
  fi
}

on_signal() {
  if (( acquiring )); then
    pending_signal=$1
  else
    exit "$1"
  fi
}

allocation_done() {
  acquiring=0
  if (( pending_signal )); then
    exit "$pending_signal"
  fi
}

allocate_workdir() {
  local status=0
  acquiring=1
  workdirs[$1]="$(trap '' HUP INT TERM; exec mktemp -d "$2")" || status=$?
  allocation_done
  return "$status"
}

cleanup() {
  trap '' HUP INT TERM
  local status=$1 result index work target backup
  result=$status
  for ((index=${#workdirs[@]} - 1; index >= 0; index--)); do
    work="${workdirs[index]}"
    [[ -n "$work" ]] || continue
    target="${targets[index]}"
    backup="$work/previous/${target##*/}"
    if (( status != 0 && index < publishing )); then
      if ! retract "$target" "$work" "${published_ids[index]}" ||
         { exists "$backup" && ! publish_into "$backup" "${target%/*}"; }; then
        echo "Rollback failed for $target; recovery files retained in $work" >&2
        continue
      fi
    fi
    if ! rm -rf "$work"; then
      echo "Could not clean up installation files in $work" >&2
      result=1
    fi
  done
  if (( locked )) && ! rmdir "$lock"; then
    echo "Could not release installation lock: $lock" >&2
    result=1
  fi
  if (( status == 0 )); then
    if (( result != 0 )); then
      echo "Installation was published, but cleanup did not finish" >&2
    else
      for target in "${paths[@]:1}"; do
        printf 'installed %s\n' "$target"
      done
    fi
  fi
  exit "$result"
}
trap 'cleanup "$?"' EXIT
trap 'on_signal 129' HUP
trap 'on_signal 130' INT
trap 'on_signal 143' TERM

mkdir -p "$data"
lock="$(CDPATH= cd -P -- "$data" && pwd -P)/.install-lock"
acquiring=1
if (trap '' HUP INT TERM; exec mkdir "$lock"); then
  locked=1
else
  echo "Could not acquire installation lock: $lock" >&2
fi
allocation_done
(( locked )) || exit 1

for target in "${paths[@]}"; do
  parent="${target%/*}"
  mkdir -p "$parent"
  physical="$(CDPATH= cd -P -- "$parent" && pwd -P)"
  targets+=("${physical%/}/${target##*/}")
done
for target in "${targets[@]}"; do
  check_target "$target" "$target"
  if [[ -L "$target" || ! -d "$target" ]]; then
    continue
  fi
  for other in "${targets[@]}"; do
    parent="${other%/*}"
    while [[ -n "$parent" ]]; do
      if [[ "$parent" -ef "$target" ]]; then
        echo "Overlapping installation paths: $target and $other" >&2
        exit 1
      fi
      parent="${parent%/*}"
    done
  done
done

allocate_workdir 0 "${targets[0]%/*}/.runtime.XXXXXX"
allocate_workdir 1 "${targets[1]%/*}/.local-translate.XXXXXX"
stage="${workdirs[0]}/runtime"
wrapper="${workdirs[1]}/local-translate"
mkdir -m 700 "$stage"

make --no-print-directory -C "$root" build OUTPUT="$stage"
binary="$stage/local-translate"
metal="$stage/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
if [[ ! -f "$binary" || -L "$binary" || ! -s "$binary" || ! -x "$binary" ]]; then
  echo "Missing staged executable: $binary" >&2
  exit 1
fi
if [[ ! -f "$metal" || -L "$metal" || ! -s "$metal" ]]; then
  echo "Missing staged Metal library: $metal" >&2
  exit 1
fi
invalid="$(find "$stage" ! -type d ! -type f -print)"
if [[ -n "$invalid" ]]; then
  echo "Invalid staged runtime entry: $invalid" >&2
  exit 1
fi

cat > "$wrapper" <<'EOF'
#!/bin/sh
# Managed by LocalTranslate
exec "$HOME/.local/share/local-translate/runtime/local-translate" "$@"
EOF
chmod 755 "$wrapper"

for work in "${workdirs[@]}"; do
  mkdir "$work/previous"
done
for ((index=0; index < ${#targets[@]}; index++)); do
  target="${targets[index]}"
  work="${workdirs[index]}"
  check_target "$target" "$target"
  published_ids[index]="$(file_identity "$work/${target##*/}")"
  publishing=$((index + 1))
  if exists "$target" && ! move_into "$target" "$work/previous"; then
    echo "Could not back up $target" >&2
    exit 1
  fi
  check_target "$target" "$work/previous/${target##*/}"
  if ! publish_into "$work/${target##*/}" "${target%/*}"; then
    echo "Could not publish $target" >&2
    exit 1
  fi
done

for ((index=0; index < ${#targets[@]}; index++)); do
  if [[ ! "${paths[index]%/*}" -ef "${targets[index]%/*}" ]]; then
    echo "Installation parent path no longer resolves: ${paths[index]%/*}" >&2
    exit 1
  fi
done
