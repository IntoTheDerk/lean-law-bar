import Foundation

public enum HostBuildShims {
    private static let lockedExecInnerScript = """
          marker="$1"
          pidfile="$2"
          real_cmd="$3"
          announced="${4:-0}"
          shift 4
          : > "$marker" 2>/dev/null || true
          echo "$$" > "$pidfile" 2>/dev/null || true
          inner_child=""
          inner_cleanup() {
            if [ -n "$inner_child" ]; then
              pkill -TERM -P "$inner_child" 2>/dev/null || true
              kill -TERM "$inner_child" 2>/dev/null || true
              wait "$inner_child" 2>/dev/null || true
              inner_child=""
            fi
            rm -f "$pidfile" 2>/dev/null || true
          }
          on_sig() {
            inner_cleanup
            exit 143
          }
          on_exit() {
            rm -f "$pidfile" 2>/dev/null || true
          }
          trap on_sig INT TERM HUP
          trap on_exit EXIT
          if [ -n "${LEANLAWBAR_CHECK_LAKE_PID:-}" ] && [ "$LEANLAWBAR_CHECK_LAKE_PID" -gt 1 ] && ! kill -0 "$LEANLAWBAR_CHECK_LAKE_PID" 2>/dev/null; then
            exit 143
          fi
          if [ "$announced" = "1" ]; then
            echo "[LeanLawBar] Acquired lake build slot" >&2
          fi
          if [ -n "${LEANLAWBAR_OVERLAY_SETUP:-}" ]; then
            REAL_SYSROOT=$(env -u LAKE_OVERRIDE_LEAN -u LEAN_SYSROOT "$real_cmd" env /usr/bin/printenv LEAN_SYSROOT 2>/dev/null || true)
            if [ -n "$REAL_SYSROOT" ] && [ -x "$REAL_SYSROOT/bin/lean" ]; then
              SYSROOT_KEY=$(printf "%s" "$REAL_SYSROOT" | tr "/: " "___")
              OVERLAY_DIR="$LEANLAWBAR_OVERLAY_DIR/sysroots/$SYSROOT_KEY"
              CUR_LINK=$(readlink "$OVERLAY_DIR/bin/lean" 2>/dev/null || true)
              if [ "$CUR_LINK" != "$LEANLAWBAR_OVERLAY_DIR/lean" ]; then
                mkdir -p "$LEANLAWBAR_OVERLAY_DIR/sysroots" 2>/dev/null || true
                TMP_OV="$LEANLAWBAR_OVERLAY_DIR/sysroots/.tmp.$$"
                rm -rf "$TMP_OV" 2>/dev/null || true
                mkdir -p "$TMP_OV/bin" 2>/dev/null || true
                for item in lib include share src; do
                  if [ -e "$REAL_SYSROOT/$item" ]; then
                    ln -s "$REAL_SYSROOT/$item" "$TMP_OV/$item" 2>/dev/null || true
                  fi
                done
                for binitem in "$REAL_SYSROOT/bin/"*; do
                  [ -e "$binitem" ] || continue
                  bname=${binitem##*/}
                  [ "$bname" = "lean" ] && continue
                  ln -s "$binitem" "$TMP_OV/bin/$bname" 2>/dev/null || true
                done
                ln -s "$LEANLAWBAR_OVERLAY_DIR/lean" "$TMP_OV/bin/lean" 2>/dev/null || true
                rm -rf "$OVERLAY_DIR" 2>/dev/null || true
                mv "$TMP_OV" "$OVERLAY_DIR" 2>/dev/null || rm -rf "$TMP_OV"
              fi
              if [ -x "$OVERLAY_DIR/bin/lean" ]; then
                export LAKE_OVERRIDE_LEAN=1
                export LEAN_SYSROOT="$OVERLAY_DIR"
                export LEANLAWBAR_REAL_SYSROOT="$REAL_SYSROOT"
                export LEANLAWBAR_REAL_LEAN="$REAL_SYSROOT/bin/lean"
              fi
            fi
          fi
          if [ "${LEANLAWBAR_EXPORT_SELF_PID:-0}" = "1" ]; then
            export LEANLAWBAR_LAKE_SHIM_PID="$$"
          fi
          unset LEANLAWBAR_CHECK_LAKE_PID LEANLAWBAR_EXPORT_SELF_PID LEANLAWBAR_OVERLAY_SETUP LEANLAWBAR_OVERLAY_DIR
          if [ -x /usr/sbin/taskpolicy ] && [ -x /usr/bin/nice ]; then
            /usr/sbin/taskpolicy -b -c background -d throttle /usr/bin/nice -n 20 "$real_cmd" "$@" &
          else
            "$real_cmd" "$@" &
          fi
          inner_child=$!
          wait "$inner_child"
          rc=$?
          inner_child=""
          exit "$rc"
        """

    public static func lakeShimScript(shimsDirPath: String) -> String {
        """
        #!/bin/sh
        # LeanLawBar host-safe lake build gate (prevents concurrent OOM/load stampedes and CPU pinning)
        SHIM_DIR="\(shimsDirPath)"
        REAL_LAKE=""
        if [ -x "$HOME/.elan/bin/lake" ]; then
          REAL_LAKE="$HOME/.elan/bin/lake"
        else
          OLD_IFS="$IFS"
          IFS=:
          for d in $PATH; do
            [ -z "$d" ] && continue
            case "$d" in
              "$SHIM_DIR"|"$SHIM_DIR"/*) continue ;;
            esac
            if [ -x "$d/lake" ]; then
              REAL_LAKE="$d/lake"
              break
            fi
          done
          IFS="$OLD_IFS"
        fi
        if [ -z "$REAL_LAKE" ]; then
          echo "LeanLawBar lake shim: real lake binary not found" >&2
          exit 127
        fi

        case "${1:-}" in
          --version|--help|-h|check-build|check-test|check-lint|scripts|translate-config)
            exec "$REAL_LAKE" "$@"
            ;;
        esac

        LOCK_BASE="${LEANLAWBAR_LAKE_LOCK_DIR:-$HOME/Library/Application Support/LeanLawBar/locks}/lake"
        mkdir -p "$LOCK_BASE" 2>/dev/null || true
        MAX_SLOTS="${LEANLAWBAR_MAX_LAKE_BUILDS:-1}"
        case "$MAX_SLOTS" in
          ''|*[!0-9]*) MAX_SLOTS=1 ;;
        esac
        [ "$MAX_SLOTS" -lt 1 ] && MAX_SLOTS=1
        [ "$MAX_SLOTS" -gt 4 ] && MAX_SLOTS=4

        child_pid=""
        acquire_marker="$LOCK_BASE/.acq.$$"
        rm -f "$acquire_marker" 2>/dev/null || true
        cleanup() {
          if [ -n "$child_pid" ]; then
            pkill -TERM -P "$child_pid" 2>/dev/null || true
            kill -TERM "$child_pid" 2>/dev/null || true
            wait "$child_pid" 2>/dev/null || true
            child_pid=""
          fi
          rm -f "$acquire_marker" 2>/dev/null || true
        }
        trap 'cleanup; exit 143' INT TERM HUP
        trap 'rm -f "$acquire_marker" 2>/dev/null || true' EXIT

        unset LEANLAWBAR_CHECK_LAKE_PID LEANLAWBAR_EXPORT_SELF_PID LEANLAWBAR_OVERLAY_SETUP LEANLAWBAR_OVERLAY_DIR
        export LEANLAWBAR_LAKE_SHIM_PID="$$"
        if [ -x "$SHIM_DIR/lean" ]; then
          export LEANLAWBAR_OVERLAY_SETUP=1
          export LEANLAWBAR_OVERLAY_DIR="$SHIM_DIR"
        fi
        announced_wait=0
        while true; do
          i=0
          while [ "$i" -lt "$MAX_SLOTS" ]; do
            slot_file="$LOCK_BASE/slot-$i.lock"
            /usr/bin/lockf -k -s -t 0 "$slot_file" /bin/sh -c '
        \(lockedExecInnerScript)
            ' sh "$acquire_marker" "$slot_file.pid" "$REAL_LAKE" "$announced_wait" "$@" &
            child_pid=$!
            wait "$child_pid"
            rc=$?
            child_pid=""
            if [ -e "$acquire_marker" ]; then
              rm -f "$acquire_marker" 2>/dev/null || true
              exit "$rc"
            fi
            i=$((i + 1))
          done
          if [ "$announced_wait" -eq 0 ]; then
            echo "[LeanLawBar] Waiting for lake build slot ($MAX_SLOTS max)..." >&2
            announced_wait=1
          fi
          sleep 1
        done
        """
    }

    public static func leanShimScript(shimsDirPath: String) -> String {
        """
        #!/bin/sh
        # LeanLawBar host-safe lean compiler gate (Background QoS, serial/capped instances, capped -j threads)
        # Never emit extra stdout/stderr here: Lake parses lean --json stdout and treats stderr as diagnostics.
        SHIM_DIR="\(shimsDirPath)"
        REAL_LEAN=""
        if [ -n "${LEANLAWBAR_REAL_LEAN:-}" ] && [ -x "$LEANLAWBAR_REAL_LEAN" ]; then
          REAL_LEAN="$LEANLAWBAR_REAL_LEAN"
        elif [ -x "$HOME/.elan/bin/lean" ]; then
          REAL_LEAN="$HOME/.elan/bin/lean"
        else
          OLD_IFS="$IFS"
          IFS=:
          for d in $PATH; do
            [ -z "$d" ] && continue
            case "$d" in
              "$SHIM_DIR"|"$SHIM_DIR"/*) continue ;;
            esac
            if [ -x "$d/lean" ]; then
              REAL_LEAN="$d/lean"
              break
            fi
          done
          IFS="$OLD_IFS"
        fi
        if [ -z "$REAL_LEAN" ]; then
          echo "LeanLawBar lean shim: real lean binary not found" >&2
          exit 127
        fi

        if [ -n "${LEANLAWBAR_REAL_SYSROOT:-}" ]; then
          export LEAN_SYSROOT="$LEANLAWBAR_REAL_SYSROOT"
        else
          case "${LEAN_SYSROOT:-}" in
            "$SHIM_DIR"/sysroots/*) unset LEAN_SYSROOT ;;
          esac
        fi

        if [ "$#" -eq 0 ]; then
          exec "$REAL_LEAN"
        fi

        HAS_THREADS=0
        for arg in "$@"; do
          case "$arg" in
            --version|-v|--githash|--print-prefix|--print-libdir|--help|-h|--features|--dump-ast|--server|--worker)
              exec "$REAL_LEAN" "$@"
              ;;
            -j|-j*|--threads|--threads=*)
              HAS_THREADS=1
              ;;
          esac
        done

        LOCK_BASE="${LEANLAWBAR_LAKE_LOCK_DIR:-$HOME/Library/Application Support/LeanLawBar/locks}/lean"
        mkdir -p "$LOCK_BASE" 2>/dev/null || true
        MAX_PROCS="${LEANLAWBAR_MAX_LEAN_PROCS:-1}"
        case "$MAX_PROCS" in
          ''|*[!0-9]*) MAX_PROCS=1 ;;
        esac
        [ "$MAX_PROCS" -lt 1 ] && MAX_PROCS=1
        [ "$MAX_PROCS" -gt 4 ] && MAX_PROCS=4

        LEAN_THREADS="${LEANLAWBAR_LEAN_THREADS:-1}"
        case "$LEAN_THREADS" in
          ''|*[!0-9]*) LEAN_THREADS=1 ;;
        esac
        [ "$LEAN_THREADS" -lt 1 ] && LEAN_THREADS=1
        [ "$LEAN_THREADS" -gt 4 ] && LEAN_THREADS=4

        if [ "$HAS_THREADS" -eq 0 ]; then
          set -- -j "$LEAN_THREADS" "$@"
        fi

        child_pid=""
        acquire_marker="$LOCK_BASE/.acq.$$"
        rm -f "$acquire_marker" 2>/dev/null || true
        cleanup() {
          if [ -n "$child_pid" ]; then
            pkill -TERM -P "$child_pid" 2>/dev/null || true
            kill -TERM "$child_pid" 2>/dev/null || true
            wait "$child_pid" 2>/dev/null || true
            child_pid=""
          fi
          rm -f "$acquire_marker" 2>/dev/null || true
        }
        trap 'cleanup; exit 143' INT TERM HUP
        trap 'rm -f "$acquire_marker" 2>/dev/null || true' EXIT

        ORIG_PPID="${PPID:-}"
        if [ -z "$ORIG_PPID" ]; then
          ORIG_PPID=$(ps -o ppid= -p $$ 2>/dev/null | tr -d ' ')
        fi
        case "$ORIG_PPID" in
          ''|*[!0-9]*) ORIG_PPID="" ;;
        esac
        LAKE_SHIM_PID="${LEANLAWBAR_LAKE_SHIM_PID:-}"
        case "$LAKE_SHIM_PID" in
          ''|*[!0-9]*) LAKE_SHIM_PID="" ;;
        esac
        parent_gone() {
          if [ -n "$ORIG_PPID" ] && [ "$ORIG_PPID" -gt 1 ] && ! kill -0 "$ORIG_PPID" 2>/dev/null; then
            return 0
          fi
          if [ -n "$LAKE_SHIM_PID" ] && [ "$LAKE_SHIM_PID" -gt 1 ] && ! kill -0 "$LAKE_SHIM_PID" 2>/dev/null; then
            return 0
          fi
          if [ -n "$LAKE_SHIM_PID" ] && [ "$ORIG_PPID" = "1" ]; then
            return 0
          fi
          return 1
        }

        unset LEANLAWBAR_CHECK_LAKE_PID LEANLAWBAR_OVERLAY_SETUP LEANLAWBAR_OVERLAY_DIR
        if [ -n "$LAKE_SHIM_PID" ]; then
          export LEANLAWBAR_CHECK_LAKE_PID="$LAKE_SHIM_PID"
        fi
        export LEANLAWBAR_EXPORT_SELF_PID=1

        while true; do
          if parent_gone; then
            cleanup
            exit 143
          fi
          i=0
          while [ "$i" -lt "$MAX_PROCS" ]; do
            slot_file="$LOCK_BASE/slot-$i.lock"
            /usr/bin/lockf -k -s -t 0 "$slot_file" /bin/sh -c '
        \(lockedExecInnerScript)
            ' sh "$acquire_marker" "$slot_file.pid" "$REAL_LEAN" "0" "$@" &
            child_pid=$!
            wait "$child_pid"
            rc=$?
            child_pid=""
            if [ -e "$acquire_marker" ]; then
              rm -f "$acquire_marker" 2>/dev/null || true
              exit "$rc"
            fi
            i=$((i + 1))
          done
          if parent_gone; then
            cleanup
            exit 143
          fi
          /bin/sleep 0.25 2>/dev/null || sleep 1
        done
        """
    }

    public static let zshStartupShimFiles: [String] = [".zshenv", ".zprofile", ".zshrc", ".zlogin"]

    public static func zshStartupShimScript(dotfileName: String, shimsDirPath: String) -> String {
        """
        # LeanLawBar login-shell shim: preserves user profile while keeping throttled lake/lean shims first in PATH
        _llb_orig="${LEANLAWBAR_ORIG_ZDOTDIR:-$HOME}"
        if [ -n "$_llb_orig" ] && [ "$_llb_orig" != "${ZDOTDIR:-}" ] && [ -r "$_llb_orig/\(dotfileName)" ]; then
          . "$_llb_orig/\(dotfileName)"
        fi
        unset _llb_orig
        case "${PATH:-}:" in
          "\(shimsDirPath):"*) ;;
          *) export PATH="\(shimsDirPath)${PATH:+:$PATH}" ;;
        esac
        """
    }

    public static func shouldWarmSharedLakeCache(
        updatedHead: Bool,
        oleanModifiedAt: Date?,
        headCommitDate: Date?,
        seedExists: Bool
    ) -> Bool {
        if updatedHead { return true }
        guard let oleanModifiedAt else { return true }
        if !seedExists { return true }
        if let headCommitDate, oleanModifiedAt < headCommitDate {
            return true
        }
        return false
    }
}
