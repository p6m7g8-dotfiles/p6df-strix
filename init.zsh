# shellcheck shell=bash
######################################################################
#<
#
# Function: p6df::modules::strix::deps()
#
#>
######################################################################
p6df::modules::strix::deps() {
  ModuleDeps=(
    p6m7g8-dotfiles/p6df-docker
    p6m7g8-dotfiles/p6df-aws
  )
}

# GAP strix.md: planned, its purpose is not decided yet; not built

######################################################################
#<
#
# Function: p6df::modules::strix::aliases::init(_module, _dir)
#
#  Args:
#	_module -
#	_dir -
#
#>
######################################################################
p6df::modules::strix::aliases::init() {
  local _module="$1"
  local _dir="$2"

  # never "strix" itself
  p6_alias "strixr" "strix-run"
  p6_alias "strixv" "command strix view"
  p6_alias "strixu" "p6df::modules::strix::update"

  p6_return_void
}

######################################################################
#<
#
# Function: p6df::modules::strix::path::init(_module, _dir)
#
#  Args:
#	_module -
#	_dir -
#
#  Environment:	 P6_DFZ_SRC_P6M7G8_DOTFILES_DIR
#>
######################################################################
p6df::modules::strix::path::init() {
  local _module="$1"
  local _dir="$2"

  p6_path_if "$P6_DFZ_SRC_P6M7G8_DOTFILES_DIR/p6df-strix/bin"

  p6_return_void
}

######################################################################
#<
#
# Function: p6df::modules::strix::install()
#
#  Returns:
#	true -
#
#>
######################################################################
p6df::modules::strix::install() {

  if command -v strix >/dev/null 2>&1; then
    p6_msg "strix: already installed, $(strix --version 2>/dev/null)"
    p6_return_true
    return
  fi

  # the upstream installer, from the Strix README
  curl -sSL https://strix.ai/install | bash
}

######################################################################
#<
#
# Function: p6df::modules::strix::update()
#
#>
######################################################################
p6df::modules::strix::update() {

  command strix --update
}

######################################################################
#<
#
# Function: bool rc = p6df::modules::strix::docker::check()
#
#  Returns:
#	bool - rc
#
#>
######################################################################
p6df::modules::strix::docker::check() {

  if ! command -v docker >/dev/null 2>&1; then
    p6_error "strix: docker is not installed"
    p6_return_false
    return
  fi
  if ! docker info >/dev/null 2>&1; then
    p6_error "strix: Docker is not running; start it and try again"
    p6_return_false
    return
  fi

  p6_return_true
}

######################################################################
#<
#
# Function: p6df::modules::strix::docker::pull()
#
#  Environment:	 STRIX_IMAGE
#>
######################################################################
p6df::modules::strix::docker::pull() {

  p6df::modules::strix::docker::check || return
  # the sandbox image that Strix 1.8.1 uses; STRIX_IMAGE is a full reference, as in Strix
  docker pull "${STRIX_IMAGE:-ghcr.io/usestrix/strix-sandbox:1.4.2}"
}

######################################################################
#<
#
# Function: bool rc = p6df::modules::strix::stop(run_pid)
#
#  Args:
#	run_pid - the pid that strix-run printed when it started
#
#  Returns:
#	bool - rc
#
#  Environment:	 HOME STRIX_RUN_STATE_DIR
#>
######################################################################
p6df::modules::strix::stop() {
  local run_pid="$1"

  case $run_pid in
  '' | *[!0-9]*)
    p6_error "usage: p6df::modules::strix::stop RUN_PID"
    p6_return_false
    return
    ;;
  esac

  # only a pid that strix-run recorded is ever stopped
  local state="${STRIX_RUN_STATE_DIR:-$HOME/.strix/runs}/$run_pid"
  if ! test -r "$state"; then
    p6_error "strix: no strix-run state for pid $run_pid"
    p6_return_false
    return
  fi

  local line run_id=""
  local -a tmps=()
  while IFS= read -r line; do
    case $line in
    "run_id "*) run_id="${line#run_id }" ;;
    "tmp "*) tmps+=("${line#tmp }") ;;
    esac
  done <"$state"
  case $run_id in
  '' | *[!A-Za-z0-9._-]*)
    p6_error "strix: bad run id in $state"
    p6_return_false
    return
    ;;
  esac

  # headless Strix ignores INT and TERM, so the tree is KILLed; only when the
  # pid is still a strix-run (a reused pid is left alone), never pid 0, pid 1
  # or this shell, and never more than 100 processes
  local cmd tree count p
  cmd=$(ps -o command= -p "$run_pid" 2>/dev/null)
  case $cmd in
  *strix-run*)
    tree=$(ps -A -o pid=,ppid= | awk -v root="$run_pid" -v self="$$" '
      { parent[$1] = $2 }
      END {
        keep[root] = 1
        changed = 1
        while (changed) {
          changed = 0
          for (p in parent)
            if (!(p in keep) && (parent[p] in keep)) { keep[p] = 1; changed = 1 }
        }
        for (p in keep)
          if (p + 0 > 1 && p + 0 != self + 0) print p
      }')
    count=$(printf '%s\n' "$tree" | awk 'NF { n++ } END { print n + 0 }')
    if [ "$count" -gt 100 ]; then
      p6_error "strix: $count processes under pid $run_pid; not killing them"
      p6_return_false
      return
    fi
    while IFS= read -r p; do
      [ -n "$p" ] && kill -KILL "$p" 2>/dev/null
    done <<EOF
$tree
EOF
    ;;
  *)
    p6_msg "strix: pid $run_pid is not a running strix-run; cleaning up only"
    ;;
  esac

  # only this run's sandbox containers, by the label Strix sets from STRIX_RUN_ID
  local id
  for id in $(docker ps -aq --filter "label=strix-run-id=$run_id" 2>/dev/null); do
    docker rm -f "$id" >/dev/null
  done

  local f
  for f in "${tmps[@]}"; do
    case ${f##*/} in
    strix-run.*) test -f "$f" && test -O "$f" && rm -f "$f" ;;
    esac
  done
  rm -f "$state"

  p6_return_true
}

######################################################################
#<
#
# Function: words strix $STRIX_LLM = p6df::modules::strix::profile::mod()
#
#  Returns:
#	words - strix $STRIX_LLM
#
#  Environment:	 STRIX_LLM
#>
######################################################################
p6df::modules::strix::profile::mod() {

  p6_return_words 'strix' '$STRIX_LLM'
}
