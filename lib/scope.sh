# shellcheck shell=sh
# sr_kind, sr_key, sr_path, sr_sch and sr_pass are set here for the caller
# shellcheck disable=SC2034
# Target and scope checks for strix-run. POSIX sh; sourced, not run.
#
# sr_classify sorts a value the way Strix does (URL, IP, local path, domain),
# refuses what strix-run does not support, and normalizes it for matching.
# sr_matches compares a classified target with a classified scope entry.
# sr_dir_broad flags a directory too broad to be In scope.

sr_lc() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

# sr_classify VALUE MODE: MODE is target or scope.
# Sets sr_kind (url, host, ip or dir), sr_key (host[:port] or real path),
# sr_path (URL path, no trailing slash), sr_sch (http, https or empty) and
# sr_pass (what strix gets). A scope entry has a scheme only when it is
# written with one. A bare target is scanned as https, except a bare IP
# without a port, which Strix scans as a whole host and so has no scheme.
# Prints the reason and returns 1 when VALUE is refused.
sr_classify() {
  sr_v=$1
  sr_kind="" sr_key="" sr_path="" sr_sch="" sr_pass=$1
  case $sr_v in
    '') echo "empty entry" >&2; return 1 ;;
    *[[:cntrl:]]*) echo "control characters are not allowed: $sr_v" >&2; return 1 ;;
    *'*'*) echo "wildcards are not allowed: $sr_v" >&2; return 1 ;;
    *'['* | *']'*) echo "IPv6 addresses are not supported: $sr_v" >&2; return 1 ;;
    git@* | git://*) echo "use the https URL of a repository: $sr_v" >&2; return 1 ;;
  esac

  case $sr_v in
    *://*)
      sr_scheme=$(sr_lc "${sr_v%%://*}")
      case $sr_scheme in
        http | https) ;;
        *) echo "only http and https URLs are supported: $sr_v" >&2; return 1 ;;
      esac
      sr_rest=${sr_v#*://}
      sr_auth=${sr_rest%%[/?#]*}
      sr_p=${sr_rest#"$sr_auth"}
      sr_p=${sr_p%%[?#]*}
      case $sr_auth in
        *@*) echo "credentials in a URL are not allowed: $sr_v" >&2; return 1 ;;
      esac
      sr_host_port "$sr_auth" "$sr_scheme" "$sr_v" || return 1
      case $sr_p in
        *" "* | *"\\"*) echo "encode the path of the URL: $sr_v" >&2; return 1 ;;
      esac
      case "$(sr_lc "$sr_p")" in
        *%2e* | *%2f* | *%5c*) echo "encoded dots or slashes are not allowed in a path: $sr_v" >&2; return 1 ;;
      esac
      while :; do
        case $sr_p in
          */) sr_p=${sr_p%/} ;;
          *) break ;;
        esac
      done
      case "$sr_p/" in
        *//* | */./* | */../*) echo "the path must be plain, without //, . or ..: $sr_v" >&2; return 1 ;;
      esac
      sr_path=$sr_p
      sr_sch=$sr_scheme
      [ "$sr_kind" = ip ] || sr_kind=url
      return 0
      ;;
  esac

  # digits and dots, a slash, then digits: a CIDR range
  case $sr_v in
    */[0-9]*)
      case ${sr_v%%/*} in
        '' | *[!0-9.]*) ;;
        *) echo "CIDR ranges are not allowed: $sr_v" >&2; return 1 ;;
      esac
      ;;
  esac

  # local directories: targets as Strix finds them, scope entries absolute only
  sr_d=""
  # a literal ~ is expanded here on purpose, as Strix does
  # shellcheck disable=SC2088
  case $sr_v in
    '~') sr_d=$HOME ;;
    '~/'*) sr_d="$HOME/${sr_v#\~/}" ;;
    /*) sr_d=$sr_v ;;
    *)
      if [ "$2" = target ] && [ -e "$sr_v" ]; then
        sr_d=$sr_v
      else
        case $sr_v in
          . | .. | ./* | ../*)
            if [ "$2" = scope ]; then
              echo "use an absolute path in the scope file: $sr_v" >&2
            else
              echo "no such directory: $sr_v" >&2
            fi
            return 1
            ;;
        esac
      fi
      ;;
  esac
  if [ -n "$sr_d" ]; then
    if [ ! -e "$sr_d" ]; then
      echo "no such directory: $sr_v" >&2
      return 1
    fi
    if [ ! -d "$sr_d" ]; then
      echo "only directories are supported as local targets: $sr_v" >&2
      return 1
    fi
    sr_key=$(cd -- "$sr_d" 2>/dev/null && pwd -P) || {
      echo "cannot resolve: $sr_v" >&2
      return 1
    }
    sr_kind=dir
    sr_pass=$sr_key
    return 0
  fi

  case $sr_v in
    *.git) echo "use the https URL of a repository: $sr_v" >&2; return 1 ;;
    */*) echo "use the full https:// URL: $sr_v" >&2; return 1 ;;
  esac
  # a bare domain or IP is scanned as https
  sr_host_port "$sr_v" https "$sr_v" || return 1
  [ "$sr_kind" = ip ] || sr_kind=host
  if [ "$2" = target ]; then
    case $sr_kind:$sr_v in
      ip:*:*) sr_sch=https ;;
      ip:*) sr_sch="" ;;
      *) sr_sch=https ;;
    esac
  fi
  return 0
}

# sr_host_port AUTHORITY SCHEME ORIGINAL: sets sr_key, and sr_kind=ip for IPv4
sr_host_port() {
  sr_h=$(sr_lc "$1")
  sr_port=""
  case $sr_h in
    *:*:*) echo "IPv6 addresses are not supported: $3" >&2; return 1 ;;
    *:*)
      sr_port=${sr_h#*:}
      sr_h=${sr_h%%:*}
      case $sr_port in
        '' | *[!0-9]* | 0*) echo "bad port: $3" >&2; return 1 ;;
      esac
      ;;
  esac
  sr_h=${sr_h%.}
  case $sr_h in
    '' | .* | *..* | *[!a-z0-9.-]*) echo "bad host: $3" >&2; return 1 ;;
  esac
  case "$2:$sr_port" in
    http:80 | https:443) sr_port="" ;;
  esac
  case $sr_h in
    *[!0-9.]*)
      case $sr_h in
        *.*) ;;
        *)
          if [ "$2" = https ] && [ "$3" = "$1" ]; then
            echo "a bare name needs a dot, or use a full URL: $3" >&2
            return 1
          fi
          ;;
      esac
      ;;
    *)
      sr_ipv4_ok "$sr_h" || {
        echo "bad IPv4 address: $3" >&2
        return 1
      }
      sr_kind=ip
      ;;
  esac
  sr_key=$sr_h${sr_port:+:$sr_port}
  return 0
}

sr_ipv4_ok() {
  sr_o=$1
  sr_n=0
  while [ -n "$sr_o" ]; do
    sr_part=${sr_o%%.*}
    case $sr_o in
      *.*) sr_o=${sr_o#*.} ;;
      *) sr_o="" ;;
    esac
    case $sr_part in
      '' | 0?* | ????*) return 1 ;;
    esac
    [ "$sr_part" -le 255 ] || return 1
    sr_n=$((sr_n + 1))
  done
  [ "$sr_n" -eq 4 ]
}

# sr_matches TKIND TKEY TPATH TSCH SKIND SKEY SPATH SSCH
sr_matches() {
  if [ "$1" = dir ] || [ "$5" = dir ]; then
    [ "$1" = dir ] && [ "$5" = dir ] || return 1
    [ "$6" = / ] && return 0
    [ "$2" = "$6" ] && return 0
    case $2 in "$6"/*) return 0 ;; esac
    return 1
  fi
  [ "$2" = "$6" ] || return 1
  # an entry with a scheme admits that scheme only
  [ -z "$8" ] || [ "$4" = "$8" ] || return 1
  [ -z "$7" ] && return 0
  [ "$3" = "$7" ] && return 0
  case $3 in "$7"/*) return 0 ;; esac
  return 1
}

# sr_dir_broad KEY: 0 when the real path KEY is /, HOME, or a folder above HOME
sr_dir_broad() {
  [ "$1" = / ] && return 0
  sr_home=$(cd -- "${HOME:-/}" 2>/dev/null && pwd -P) || return 1
  [ "$1" = "$sr_home" ] && return 0
  case $sr_home in "$1"/*) return 0 ;; esac
  return 1
}
