#!/usr/bin/env bash
# Runs the same checks as CI (.github/workflows/ci.yml) on this machine.
#
#   tools/check-all.sh          everything
#   tools/check-all.sh --fix    apply formatters first
#
# Needs: flutter, cargo, clang-format 23.x, cppcheck, ESP-IDF at ~/esp/esp-idf,
# and a Python with `cryptography` (set PYTHON=... to choose one).
set -uo pipefail
cd "$(dirname "$0")/.."

PYTHON="${PYTHON:-python3}"
failed=()

step() {
    local name=$1
    shift
    printf '\n\033[1m== %s\033[0m\n' "$name"
    if "$@"; then
        printf '\033[32mok\033[0m  %s\n' "$name"
    else
        printf '\033[31mFAIL\033[0m  %s\n' "$name"
        failed+=("$name")
    fi
}

if [ "${1:-}" = "--fix" ]; then
    clang-format -i firmware/main/*.[ch] firmware/host_test/*.[ch]
    (cd app && dart format lib test >/dev/null)
    (cd agent && cargo fmt)
fi

step "app: format" bash -c 'cd app && dart format --output=none --set-exit-if-changed lib test'
step "app: analyze" bash -c 'cd app && flutter analyze --fatal-infos'
step "app: test" bash -c 'cd app && flutter test'

step "agent: format" bash -c 'cd agent && cargo fmt --check'
step "agent: clippy" bash -c 'cd agent && cargo clippy --all-targets --quiet -- -D warnings'
step "agent: test" bash -c 'cd agent && cargo test --quiet'
# Type-check for Windows too, to catch Unix-only APIs before CI's Windows job does.
if rustup target list --installed 2>/dev/null | grep -q x86_64-pc-windows-gnu; then
    step "agent: clippy (Windows target)" bash -c 'cd agent &&
        cargo clippy --target x86_64-pc-windows-gnu --all-targets --quiet -- -D warnings'
else
    echo "(skipping Windows type-check: rustup target add x86_64-pc-windows-gnu)"
fi

step "firmware: clang-format" clang-format --dry-run --Werror firmware/main/*.[ch] firmware/host_test/*.[ch]
step "firmware: unit tests (ASan + UBSan)" bash -c 'cmake -S firmware/host_test -B build/host_test \
    -DCMAKE_BUILD_TYPE=Debug >/dev/null && cmake --build build/host_test -j 8 >/dev/null &&
    ctest --test-dir build/host_test --output-on-failure'
step "firmware: cppcheck" bash -c 'cd firmware && cppcheck --enable=warning,performance,portability,style \
    --inline-suppr --std=c11 --quiet --suppress=missingIncludeSystem \
    --suppressions-list=cppcheck-suppressions.txt --error-exitcode=1 -I main main/*.c'
# Out-of-tree build dir: ESP-IDF can't build under a path containing spaces.
step "firmware: build (-Werror)" bash -c '. ~/esp/esp-idf/export.sh >/dev/null 2>&1 &&
    cd firmware && idf.py -B ~/esp/builds/clipbridge build >/dev/null'

step "protocol: test vectors" "$PYTHON" tools/check_vectors.py

echo
if [ ${#failed[@]} -eq 0 ]; then
    printf '\033[32mAll checks passed.\033[0m\n'
else
    printf '\033[31mFailed:\033[0m %s\n' "${failed[@]}"
    exit 1
fi
