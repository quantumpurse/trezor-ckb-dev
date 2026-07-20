#!/usr/bin/env bash
#
# ckb_suite_tool.sh — personal dev helper for CKB integration across
# trezor-firmware and trezor-suite forks.
#
# Lives outside both repos (in trezor-ckb-dev) so it can be versioned
# independently of the upstream Trezor codebases. Edit the variables
# below when moving to a different machine.

set -euo pipefail

# ============================================================
# Configuration — edit these per machine
# ============================================================

# Absolute path to local trezor-firmware fork (the one with CKB changes).
FIRMWARE_LOCAL="/home/mlinux/quantumpurse/trezor-firmware"

# Absolute path to local trezor-suite checkout.
SUITE_ROOT="/home/mlinux/quantumpurse/trezor-suite"

# Protos to drop (mirrors the official protobuf-build.sh).
UNUSED_PROTOS=(webauthn benchmark nem nostr)

# ============================================================

SCRIPT_NAME="$(basename "$0")"
PROTOBUF_PKG="$SUITE_ROOT/packages/protobuf"
PROTOBUF_SCRIPTS="$PROTOBUF_PKG/scripts"

c_red=$'\033[31m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'; c_dim=$'\033[2m'; c_off=$'\033[0m'

log()  { printf '%b\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$c_green" "$c_off" "$*"; }
warn() { printf '%s!%s %s\n' "$c_yellow" "$c_off" "$*"; }
err()  { printf '%s✗%s %s\n' "$c_red" "$c_off" "$*" >&2; }
step() { printf '\n%s==>%s %s\n' "$c_green" "$c_off" "$*"; }

require_paths() {
    [[ -d "$FIRMWARE_LOCAL" ]] || { err "FIRMWARE_LOCAL not found: $FIRMWARE_LOCAL"; exit 1; }
    [[ -d "$SUITE_ROOT" ]]     || { err "SUITE_ROOT not found: $SUITE_ROOT"; exit 1; }
    [[ -d "$FIRMWARE_LOCAL/common/protob" ]] \
        || { err "Missing $FIRMWARE_LOCAL/common/protob"; exit 1; }
    [[ -d "$PROTOBUF_SCRIPTS" ]] \
        || { err "Missing $PROTOBUF_SCRIPTS — is SUITE_ROOT correct?"; exit 1; }
}

# Reduce a regenerated aggregator file's diff to ONLY the hunks that touch CKB,
# reverting every other-coin change back to HEAD.
#
# `buf generate` rebuilds index.ts from every staged .proto, so when the firmware
# fork is newer than the suite checkout, non-CKB messages (e.g. EthereumDefinitionAck,
# AuthenticityProofChunk) leak into index.ts and reference symbols the per-coin
# definition files — reverted to HEAD — do not export, breaking the type-check.
# CKB additions are purely additive and every CKB hunk mentions "CKB", so keeping
# only those hunks yields exactly HEAD + CKB.
#
# $1: repo-relative path to the file (cwd must be the suite repo root).
keep_ckb_hunks_only() {
    local file="$1"
    git diff --quiet HEAD -- "$file" && return 0  # unchanged → nothing to do

    local patch ckb
    patch="$(mktemp)"; ckb="$(mktemp)"
    git diff HEAD -- "$file" > "$patch"

    # Emit the file header, then only those hunks whose body adds/removes a
    # "CKB" line. keep is decided solely by hunk body (+/-) lines, never the
    # @@ context hint.
    awk '
        function flush() { if (inhunk && keep) printf "%s", hunk }
        /^@@/        { flush(); inhunk = 1; keep = 0; hunk = $0 "\n"; next }
        !inhunk      { print; next }
                     { hunk = hunk $0 "\n"; if ($0 ~ /^[+-]/ && $0 ~ /CKB/) keep = 1 }
        END          { flush() }
    ' "$patch" > "$ckb"

    git restore --source=HEAD -- "$file"
    if grep -q '^@@' "$ckb"; then
        git apply "$ckb"
    fi
    rm -f "$patch" "$ckb"
}

# ============================================================
# Commands
# ============================================================

# Copy .proto files from local firmware fork into the suite protobuf
# package's build/ staging directory. No code generation here.
cmd_sync_proto() {
    require_paths

    step "Copying .proto from $FIRMWARE_LOCAL/common/protob"
    local build="$PROTOBUF_SCRIPTS/build"
    rm -rf "$build"
    mkdir -p "$build"
    cp "$FIRMWARE_LOCAL/common/protob/"*.proto "$build/"

    for name in "${UNUSED_PROTOS[@]}"; do
        rm -f "$build/messages-$name.proto"
    done
    ok "Copied $(ls "$build" | wc -l) .proto files into $build"
}

# Run the vendor's protobuf build pipeline on the staged .proto files.
# Mirrors packages/protobuf/scripts/protobuf-build.sh (lines 50–64),
# skipping its clone+copy step because sync-proto already staged build/.
cmd_build_proto() {
    require_paths

    local build="$PROTOBUF_SCRIPTS/build"
    if [[ ! -d "$build" ]] || ! compgen -G "$build/*.proto" > /dev/null; then
        err "No staged .proto files in $build — run: $SCRIPT_NAME sync-proto"
        exit 1
    fi

    step "buf generate"
    # Filter out harmless "Unhandled: CommaToken" warnings from typebox-codegen
    # (spurious AST visitor noise; build is unaffected).
    (
        cd "$PROTOBUF_SCRIPTS"
        PATH="$SUITE_ROOT/node_modules/.bin:$PATH" buf generate 2>&1 \
            | grep -v "^Unhandled: CommaToken"
    )

    step "Post-processing generated files"
    cd "$PROTOBUF_PKG"
    perl -0777 -pi -e 's{/\*.*?\*/}{}gs; s/^\s*\n//mg' src/definitions/*.js
    # Idempotent: only append .js to relative imports that don't already end in .js
    perl -pi -e 's{from (["'"'"'])(\.\/[^"'"'"']+?)(?<!\.js)\1;}{from $1$2.js$1;}g' src/definitions/*.js

    step "Lint + format"
    yarn workspace @trezor/protobuf g:eslint --fix src/definitions/*
    yarn workspace @trezor/protobuf g:prettier --write src/definitions/*

    step "Moving messages-thp_types.ts → @trezor/protocol"
    local thp_src="$PROTOBUF_PKG/src/definitions/messages-thp_types.ts"
    local thp_dst="$SUITE_ROOT/packages/protocol/src/protocol-thp/messages/protobufTypes.ts"
    if [[ -f "$thp_src" ]]; then
        mv "$thp_src" "$thp_dst"
        ok "Moved THP types"
    else
        warn "messages-thp_types.ts not produced — skipping move"
    fi

    step "Filtering output: keep CKB files, revert others to HEAD"
    cd "$SUITE_ROOT"
    local kept=0 reverted=0 removed=0
    # Collect every file under definitions/ that was either modified or newly created.
    local changed
    changed=$(
        {
            git diff --name-only -- packages/protobuf/src/definitions/
            git ls-files --others --exclude-standard packages/protobuf/src/definitions/
        } | sort -u
    )
    while IFS= read -r f; do
        [[ -z "$f" ]] && continue
        case "$(basename "$f")" in
            messages-ckb.ts|messages-ckb_pb.js|messages-ckb_pb.d.ts)
                kept=$((kept + 1))
                ;;
            index.ts)
                # Global aggregator: keep only CKB hunks, revert other coins to HEAD.
                keep_ckb_hunks_only "$f"
                kept=$((kept + 1))
                ;;
            messages-management_pb.js|messages-management_pb.d.ts|messages_pb.js|messages_pb.d.ts)
                # HEAD's binary fileDesc files are missing CKB additions
                # (prior CKB commits updated .ts files only). Keep the regen so:
                #  - messages-management_pb maps capability 28 → 'Capability_CKB'
                #  - messages_pb maps 'MessageType_CKB*' → wire IDs 5500–5509
                kept=$((kept + 1))
                ;;
            *)
                if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
                    git restore --source=HEAD -- "$f"
                    reverted=$((reverted + 1))
                else
                    rm -f "$f"
                    removed=$((removed + 1))
                fi
                ;;
        esac
    done <<< "$changed"
    # Also revert the THP types file the pipeline moved into @trezor/protocol.
    git restore --source=HEAD -- packages/protocol/src/protocol-thp/messages/protobufTypes.ts 2>/dev/null || true
    ok "kept $kept CKB file(s), reverted $reverted, removed $removed"

    ok "build-proto done. Review with: git -C $SUITE_ROOT status packages/protobuf packages/protocol"
}

# Install deps and start the desktop dev build (Electron).
cmd_run_desktop() {
    require_paths

    step "yarn (install deps)"
    ( cd "$SUITE_ROOT" && yarn )

    # Electron's chrome-sandbox helper must be root:root 4755 on Linux,
    # otherwise startup aborts with "SUID sandbox helper ... not configured
    # correctly". yarn install often resets perms, so re-apply if needed.
    step "Verifying electron chrome-sandbox permissions"
    local sandbox="$SUITE_ROOT/node_modules/electron/dist/chrome-sandbox"
    if [[ -f "$sandbox" ]]; then
        local current
        current="$(stat -c '%U:%G %a' "$sandbox")"
        if [[ "$current" != "root:root 4755" ]]; then
            warn "chrome-sandbox is '$current', need 'root:root 4755' — fixing (sudo)"
            sudo chown root:root "$sandbox" && sudo chmod 4755 "$sandbox"
            ok "fixed"
        else
            ok "OK (root:root 4755)"
        fi
    else
        warn "chrome-sandbox not found at $sandbox"
    fi

    step "yarn suite:dev:desktop"
    cd "$SUITE_ROOT"
    exec yarn suite:dev:desktop
}

# Production build for a selected platform. Commands mirror the official
# instructions in README.md, packages/suite-desktop/README.md and
# suite-native/app/README.md.
cmd_build_suite() {
    require_paths

    local platform prebuild workdir apk
    local -a cmd
    while true; do
        log ""
        log "${c_green}Build Suite — select platform${c_off}"
        log "  ${c_green}1${c_off})  web            ${c_dim}— yarn suite:build:web${c_off}"
        log "  ${c_green}2${c_off})  desktop linux  ${c_dim}— yarn workspace @trezor/suite-desktop build:linux${c_off}"
        log "  ${c_green}3${c_off})  desktop macOS  ${c_dim}— yarn workspace @trezor/suite-desktop build:mac (macOS host only)${c_off}"
        log "  ${c_green}4${c_off})  desktop win    ${c_dim}— yarn workspace @trezor/suite-desktop build:win (Windows host only)${c_off}"
        log "  ${c_green}5${c_off})  mobile android ${c_dim}— yarn native:prebuild && gradlew assembleRelease (standalone APK)${c_off}"
        log "  ${c_green}6${c_off})  mobile iOS     ${c_dim}— yarn native:prebuild && yarn native:ios --configuration Release (macOS host only)${c_off}"
        log "  ${c_green}0${c_off})  back"
        log ""
        read -r -p "Select platform: " platform

        prebuild=""
        workdir="$SUITE_ROOT"
        case "$platform" in
            1) cmd=(yarn suite:build:web) ;;
            2) cmd=(yarn workspace @trezor/suite-desktop build:linux) ;;
            3) cmd=(yarn workspace @trezor/suite-desktop build:mac)
               [[ "$(uname -s)" == Darwin ]] || warn "README documents build:mac on a macOS host" ;;
            4) cmd=(yarn workspace @trezor/suite-desktop build:win)
               [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* ]] || warn "README documents build:win on a Windows host" ;;
            5) cmd=(env SENTRY_DISABLE_AUTO_UPLOAD=true ./gradlew assembleRelease)
               prebuild=1
               workdir="$SUITE_ROOT/suite-native/app/android"
               # Release bundling runs with NODE_ENV=production and reads
               # .env.production, which the repo doesn't ship.
               if [[ ! -f "$SUITE_ROOT/suite-native/app/.env.production" ]]; then
                   cp "$SUITE_ROOT/suite-native/app/.env.development" \
                      "$SUITE_ROOT/suite-native/app/.env.production"
                   warn "Copied .env.development → .env.production for the release JS bundle"
               fi ;;
            6) cmd=(yarn native:ios --configuration Release)
               prebuild=1
               [[ "$(uname -s)" == Darwin ]] || warn "iOS build requires a macOS host with Xcode" ;;
            0|'') return 0 ;;
            *) err "invalid choice: $platform"; continue ;;
        esac

        step "yarn (install deps)"
        ( cd "$SUITE_ROOT" && yarn )

        if [[ -n "$prebuild" ]]; then
            step "yarn native:prebuild"
            ( cd "$SUITE_ROOT" && yarn native:prebuild )
        fi

        step "${cmd[*]}"
        ( cd "$workdir" && "${cmd[@]}" )

        case "$platform" in
            1) ok "Web build output: $SUITE_ROOT/packages/suite-web/build" ;;
            2)
                local appimage
                appimage=$(compgen -G "$SUITE_ROOT/packages/suite-desktop/build-electron/Trezor-Suite*.AppImage" | head -n 1 || true)
                if [[ -n "$appimage" ]]; then
                    chmod u+x "$appimage"
                    ok "AppImage ready (chmod u+x applied): $appimage"
                    warn "On Debian/CentOS you might need to run it with --no-sandbox"
                else
                    warn "AppImage not found in packages/suite-desktop/build-electron"
                fi
                ;;
            3|4) ok "Build output: $SUITE_ROOT/packages/suite-desktop/build-electron" ;;
            5)
                apk="$SUITE_ROOT/suite-native/app/android/app/build/outputs/apk/release/app-release.apk"
                if [[ -f "$apk" ]]; then
                    ok "Standalone APK ready: $apk"
                    log "${c_dim}Install: adb install \"$apk\" — debug-keystore signed, personal testing only${c_off}"
                else
                    err "APK not found at $apk — check the gradle output above"
                fi
                ;;
            *) ok "Release app installed to the iOS Simulator/device" ;;
        esac
        return 0
    done
}

# ============================================================
# Menu
# ============================================================

show_menu() {
    log ""
    log "${c_green}╔════════════════════════════════════════════╗${c_off}"
    log "${c_green}║   CKB Suite Dev Tool                       ║${c_off}"
    log "${c_green}╚════════════════════════════════════════════╝${c_off}"
    log "  ${c_green}1${c_off})  sync-proto    ${c_dim}— copy .proto from firmware → suite${c_off}"
    log "  ${c_green}2${c_off})  build-proto   ${c_dim}— run vendor pipeline to generate bindings${c_off}"
    log "  ${c_green}3${c_off})  run-desktop   ${c_dim}— yarn && yarn suite:dev:desktop${c_off}"
    log "  ${c_green}4${c_off})  build-suite   ${c_dim}— production build (web / linux / mac / win / android / ios)${c_off}"
    log "  ${c_green}0${c_off})  exit"
    log ""
}

run_choice() {
    local choice="$1"
    case "$choice" in
        1) cmd_sync_proto ;;
        2) cmd_build_proto ;;
        3) cmd_run_desktop ;;
        4) cmd_build_suite ;;
        0|q|quit|exit) return 1 ;;
        '') ;;
        *) err "invalid choice: $choice" ;;
    esac
    return 0
}

# ============================================================
# Dispatch
# ============================================================

main() {
    # Non-interactive: ./ckb_suite_tool.sh 1   →  run option 1 once
    if [[ $# -gt 0 ]]; then
        run_choice "$1" || exit 0
        exit 0
    fi

    # Interactive menu loop
    while true; do
        show_menu
        read -r -p "Select option: " choice
        if ! run_choice "$choice"; then
            log "bye."
            break
        fi
    done
}

main "$@"
