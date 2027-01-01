# shellcheck shell=bash

# resolved at top level: inside a zsh function $0 is the function name
P6_STRIX_T_MODULE_DIR=$(cd "$(dirname "$0")/.." && pwd)

main() {

	# Support CI (P6_DFZ_SRC_P6M7G8_DOTFILES_DIR=.) and local dev environments
	local p6df_root
	p6df_root="$(cd "${P6_DFZ_SRC_P6M7G8_DOTFILES_DIR:-.}" && pwd)"

	local p6common_dir="$p6df_root/p6common"
	. "$p6common_dir/lib/_bootstrap.sh"
	p6_bootstrap "$p6common_dir"

	local mod="$P6_STRIX_T_MODULE_DIR"
	. "$mod/init.zsh"

	# a docker stub that records its arguments and lists one container
	local stub
	stub=$(cd "$(mktemp -d)" && pwd -P)
	mkdir -p "$stub/bin" "$stub/tmp" "$stub/runs"
	cat >"$stub/bin/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$STRIX_STUB_DIR/docker.log"
[ "$1" = ps ] && printf 'cid1\n'
exit 0
EOF
	chmod 755 "$stub/bin/docker"

	p6_test_setup "5"

	p6_test_start "init.zsh: syntax, no xtrace, shellcheck"
	(
		p6_test_run "zsh -n $mod/init.zsh"
		p6_test_assert_run_rc "syntax valid" 0
		p6_test_run "grep -rn 'set -[x]' $mod/init.zsh $mod/t"
		p6_test_assert_run_rc "no xtrace" 1
		if command -v shellcheck >/dev/null 2>&1; then
			p6_test_run "shellcheck -e SC1091,SC2016,SC2034,SC2155,SC3043 $mod/init.zsh"
			p6_test_assert_run_rc "shellcheck clean" 0
		else
			p6_test_skip "shellcheck" "shellcheck is not installed"
		fi
	)
	p6_test_finish

	p6_test_start "deps and aliases"
	(
		p6df::modules::strix::deps
		p6_test_assert_eq "${ModuleDeps[*]}" "p6m7g8-dotfiles/p6df-docker p6m7g8-dotfiles/p6df-aws" "docker and aws"
		p6df::modules::strix::aliases::init strix "$mod"
		p6_test_assert_contains "$(alias strixr)" "strix-run" "strixr runs strix-run"
		p6_test_assert_contains "$(alias strixv)" "command strix view" "strixv runs strix view"
		p6_test_assert_contains "$(alias strixu)" "p6df::modules::strix::update" "strixu updates"
		p6_test_run "alias strix"
		p6_test_assert_run_rc "strix itself is not aliased" 1
	)
	p6_test_finish

	p6_test_start "stop: refuses a pid that strix-run did not record"
	(
		export STRIX_RUN_STATE_DIR="$stub/runs"
		p6_test_run "p6df::modules::strix::stop 999999"
		p6_test_assert_run_rc "refused" 1
		p6_test_assert_contains "$(p6_test_run_stderr)" "no strix-run state for pid 999999" "says why"
		p6_test_run "p6df::modules::strix::stop abc"
		p6_test_assert_run_rc "not a pid" 1
	)
	p6_test_finish

	p6_test_start "stop: KILLs the run tree, removes its containers and temp files"
	(
		export STRIX_RUN_STATE_DIR="$stub/runs" STRIX_STUB_DIR="$stub"
		PATH="$stub/bin:$PATH"
		# a stand in run named strix-run: sh with a child that blocks on a fifo nobody writes
		mkfifo "$stub/fifo"
		sh -c "cat $stub/fifo; :" strix-run &
		local run_pid=$!
		local child="" n=0
		while [ -z "$child" ] && [ "$n" -lt 100000 ]; do
			child=$(ps -A -o pid=,ppid= | awk -v p="$run_pid" '$2 == p { print $1; exit }')
			n=$((n + 1))
		done
		: >"$stub/tmp/strix-run.AAAAAA"
		printf 'run_id test-run-1\ntmp %s\ntmp /etc/hosts\n' "$stub/tmp/strix-run.AAAAAA" >"$stub/runs/$run_pid"
		rm -f "$stub/docker.log"
		p6_test_run "p6df::modules::strix::stop $run_pid"
		p6_test_assert_run_rc "stop exits 0" 0
		wait "$run_pid" 2>/dev/null
		# the reparented child may linger as a zombie until init reaps it
		p6_test_run "kill -0 $run_pid 2>/dev/null || ps -o stat= -p $child 2>/dev/null | grep -q '^[^Z]'"
		p6_test_assert_run_rc "run and child gone" 1
		p6_test_run "cat $stub/docker.log"
		p6_test_assert_run_ok "this run's containers only" 0 "ps -aq --filter label=strix-run-id=test-run-1
rm -f cid1"
		p6_test_run "test ! -e $stub/tmp/strix-run.AAAAAA && test ! -e $stub/runs/$run_pid && test -e /etc/hosts"
		p6_test_assert_run_rc "temp and state removed, other paths untouched" 0
	)
	p6_test_finish

	p6_test_start "stop: a live pid that is not a strix-run is never killed"
	(
		export STRIX_RUN_STATE_DIR="$stub/runs" STRIX_STUB_DIR="$stub"
		PATH="$stub/bin:$PATH"
		mkfifo "$stub/fifo2"
		sh -c "cat $stub/fifo2; :" &
		local other_pid=$!
		printf 'run_id test-run-2\n' >"$stub/runs/$other_pid"
		rm -f "$stub/docker.log"
		p6_test_run "p6df::modules::strix::stop $other_pid"
		p6_test_assert_run_rc "stop exits 0" 0
		p6_test_assert_contains "$(p6_test_run_stdout)" "is not a running strix-run" "says so"
		p6_test_run "kill -0 $other_pid && cat $stub/docker.log && test ! -e $stub/runs/$other_pid"
		p6_test_assert_run_ok "left running, containers and state cleaned" 0 "ps -aq --filter label=strix-run-id=test-run-2
rm -f cid1"
		# the test removes its own stand in, by exact pid
		local other_child
		other_child=$(ps -A -o pid=,ppid= | awk -v p="$other_pid" '$2 == p { print $1; exit }')
		[ -z "$other_child" ] || kill -KILL "$other_child" 2>/dev/null
		kill -KILL "$other_pid" 2>/dev/null
		wait "$other_pid" 2>/dev/null
	)
	p6_test_finish

	rm -rf "$stub"

	p6_test_teardown
}

main "$@"
