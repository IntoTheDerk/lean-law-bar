import Foundation

public enum HostBuildShims {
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

        acquired=""
        child_pid=""
        cleanup() {
          if [ -n "$child_pid" ]; then
            pkill -TERM -P "$child_pid" 2>/dev/null || true
            kill -TERM "$child_pid" 2>/dev/null || true
          fi
          if [ -n "$acquired" ]; then
            rm -rf "$acquired" 2>/dev/null || true
            acquired=""
          fi
        }
        trap 'cleanup; exit 143' INT TERM HUP
        trap '[ -n "$acquired" ] && rm -rf "$acquired" 2>/dev/null || true' EXIT

        announced_wait=0
        while [ -z "$acquired" ]; do
          i=0
          while [ "$i" -lt "$MAX_SLOTS" ]; do
            slot="$LOCK_BASE/slot-$i"
            if mkdir "$slot" 2>/dev/null; then
              echo "$$" > "$slot/pid"
              acquired="$slot"
              break
            fi
            if [ -f "$slot/pid" ]; then
              owner_pid=$(cat "$slot/pid" 2>/dev/null)
              if [ -n "$owner_pid" ] && ! kill -0 "$owner_pid" 2>/dev/null; then
                rm -rf "$slot" 2>/dev/null || true
                if mkdir "$slot" 2>/dev/null; then
                  echo "$$" > "$slot/pid"
                  acquired="$slot"
                  break
                fi
              fi
            fi
            i=$((i + 1))
          done
          if [ -z "$acquired" ]; then
            if [ "$announced_wait" -eq 0 ]; then
              echo "[LeanLawBar] Waiting for lake build slot ($MAX_SLOTS max)..." >&2
              announced_wait=1
            fi
            sleep 1
          fi
        done
        if [ "$announced_wait" -eq 1 ]; then
          echo "[LeanLawBar] Acquired lake build slot" >&2
        fi

        if [ -x "$SHIM_DIR/lean" ]; then
          REAL_SYSROOT=$(env -u LAKE_OVERRIDE_LEAN -u LEAN_SYSROOT "$REAL_LAKE" env /bin/sh -c 'printf %s "$LEAN_SYSROOT"' 2>/dev/null || true)
          if [ -n "$REAL_SYSROOT" ] && [ -x "$REAL_SYSROOT/bin/lean" ]; then
            SYSROOT_KEY=$(printf '%s' "$REAL_SYSROOT" | tr '/: ' '___')
            OVERLAY_DIR="$SHIM_DIR/sysroots/$SYSROOT_KEY"
            CUR_LINK=$(readlink "$OVERLAY_DIR/bin/lean" 2>/dev/null || true)
            if [ "$CUR_LINK" != "$SHIM_DIR/lean" ]; then
              mkdir -p "$SHIM_DIR/sysroots" 2>/dev/null || true
              TMP_OV="$SHIM_DIR/sysroots/.tmp.$$"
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
              ln -s "$SHIM_DIR/lean" "$TMP_OV/bin/lean" 2>/dev/null || true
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

        export LEANLAWBAR_LAKE_SHIM_PID="$$"
        if [ -x /usr/sbin/taskpolicy ] && [ -x /usr/bin/nice ]; then
          /usr/sbin/taskpolicy -b -c background -d throttle /usr/bin/nice -n 20 "$REAL_LAKE" "$@" &
        else
          "$REAL_LAKE" "$@" &
        fi
        child_pid=$!
        wait "$child_pid"
        rc=$?
        child_pid=""
        exit "$rc"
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

        acquired=""
        child_pid=""
        cleanup() {
          if [ -n "$child_pid" ]; then
            pkill -TERM -P "$child_pid" 2>/dev/null || true
            kill -TERM "$child_pid" 2>/dev/null || true
          fi
          if [ -n "$acquired" ]; then
            rm -rf "$acquired" 2>/dev/null || true
            acquired=""
          fi
        }
        trap 'cleanup; exit 143' INT TERM HUP
        trap '[ -n "$acquired" ] && rm -rf "$acquired" 2>/dev/null || true' EXIT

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

        while [ -z "$acquired" ]; do
          if parent_gone; then
            exit 143
          fi
          i=0
          while [ "$i" -lt "$MAX_PROCS" ]; do
            slot="$LOCK_BASE/slot-$i"
            if mkdir "$slot" 2>/dev/null; then
              echo "$$" > "$slot/pid"
              acquired="$slot"
              break
            fi
            if [ -f "$slot/pid" ]; then
              owner_pid=$(cat "$slot/pid" 2>/dev/null)
              if [ -n "$owner_pid" ] && ! kill -0 "$owner_pid" 2>/dev/null; then
                rm -rf "$slot" 2>/dev/null || true
                if mkdir "$slot" 2>/dev/null; then
                  echo "$$" > "$slot/pid"
                  acquired="$slot"
                  break
                fi
              fi
            fi
            i=$((i + 1))
          done
          if [ -z "$acquired" ]; then
            /bin/sleep 0.25 2>/dev/null || sleep 1
          fi
        done

        if parent_gone; then
          cleanup
          exit 143
        fi

        if [ "$HAS_THREADS" -eq 0 ]; then
          set -- -j "$LEAN_THREADS" "$@"
        fi

        export LEANLAWBAR_LAKE_SHIM_PID="$$"
        if [ -x /usr/sbin/taskpolicy ] && [ -x /usr/bin/nice ]; then
          /usr/sbin/taskpolicy -b -c background -d throttle /usr/bin/nice -n 20 "$REAL_LEAN" "$@" &
        else
          "$REAL_LEAN" "$@" &
        fi
        child_pid=$!
        wait "$child_pid"
        rc=$?
        child_pid=""
        exit "$rc"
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
