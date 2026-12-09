#!/usr/bin/env bash
#
# Author: GauchoCode - A Software Development Agency - https://gauchocode.com
# Version: 3.15
#############################################################################
#
# Regression tests for the database lookup of the Borg backup history.
#
# Borg database dumps live in their own repository,
# projects-online/database/<project>, written by the generated borgmatic
# database configs. The history report only listed the site repository and
# reported every database as "empty" while the dumps were healthy. These tests
# drive the real helper with a fake borg on PATH; nothing touches the network.

if ! declare -F _brolit_borg_project_database_archive >/dev/null 2>&1; then
    TEST_LOADER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd -P)"
    # shellcheck disable=SC1090
    source "${TEST_LOADER_DIR}/../brolit_lite.sh" >/dev/null 2>&1
fi

################################################################################
# Test setup: fake borg on PATH
#
# Globals:
#   BORG_DB_TEST_DIR, BORG_DB_OLD_PATH, PATH
################################################################################

function borg_db_test_setup() {

    BORG_DB_TEST_DIR="$(mktemp -d)"
    BORG_DB_OLD_PATH="${PATH}"

    cat > "${BORG_DB_TEST_DIR}/borg" <<'FAKE_EOF'
#!/usr/bin/env bash
repo="${*: -1}"
echo "${repo}" >> "$(dirname "${0}")/calls.log"
case "${repo}" in
    */home/applications/hosts/web01/projects-online/database/shop.example.com)
        printf 'shop.example.com_database-2026-12-09T00:48:38\n'
        exit 0
        ;;
    */projects-online/database/nodb.example.com)
        echo 'Repository ssh://u1@box:23/home/applications/hosts/web01/projects-online/database/nodb.example.com does not exist.' >&2
        exit 2
        ;;
    */projects-online/database/other.example.com)
        printf 'Remote: some warning\nunrelated_archive-2026-12-01\n'
        exit 0
        ;;
    *)
        echo 'Connection closed by remote host. Is borg working on the server?' >&2
        exit 2
        ;;
esac
FAKE_EOF
    chmod +x "${BORG_DB_TEST_DIR}/borg"
    PATH="${BORG_DB_TEST_DIR}:${PATH}"

}

function borg_db_test_teardown() {

    PATH="${BORG_DB_OLD_PATH}"
    rm -rf "${BORG_DB_TEST_DIR}"

}

function borg_db_assert_equals() {

    local description="${1}" actual="${2}" expected="${3}"

    if [[ "${actual}" != "${expected}" ]]; then
        echo "FAILED: ${description}: expected '${expected}', got '${actual}'"
        return 1
    fi
    echo "PASSED: ${description}"

}

################################################################################
# Tests
################################################################################

function test_borg_db_latest_archive_is_reported() {

    echo "=== Test: latest database archive is read from the database repository ==="

    local archive status=0
    archive="$(_brolit_borg_project_database_archive "ssh://u1@box:23" "hosts" "web01" "shop.example.com")" || status=$?
    borg_db_assert_equals "exit status" "${status}" "0" || return 1
    borg_db_assert_equals "archive name" "${archive}" "shop.example.com_database-2026-12-09T00:48:38" || return 1
    borg_db_assert_equals "repository path matches the generated configs" "$(tail -n 1 "${BORG_DB_TEST_DIR}/calls.log")" \
        "ssh://u1@box:23/home/applications/hosts/web01/projects-online/database/shop.example.com"

}

function test_borg_db_missing_repository_is_empty_without_error() {

    echo "=== Test: a project without a database repository reads as empty ==="

    local archive status=0
    archive="$(_brolit_borg_project_database_archive "ssh://u1@box:23" "hosts" "web01" "nodb.example.com" 2>/dev/null)" || status=$?
    borg_db_assert_equals "exit status" "${status}" "0" || return 1
    borg_db_assert_equals "no archive" "${archive}" ""

}

function test_borg_db_foreign_lines_are_ignored() {

    echo "=== Test: warnings and foreign archives are not reported as the dump ==="

    local archive status=0
    archive="$(_brolit_borg_project_database_archive "ssh://u1@box:23" "hosts" "web01" "other.example.com")" || status=$?
    borg_db_assert_equals "exit status" "${status}" "0" || return 1
    borg_db_assert_equals "no archive" "${archive}" ""

}

function test_borg_db_unreadable_repository_fails() {

    echo "=== Test: an unreadable repository is a provider failure ==="

    local status=0
    _brolit_borg_project_database_archive "ssh://u1@box:23" "hosts" "web01" "down.example.com" >/dev/null 2>&1 || status=$?
    borg_db_assert_equals "non-zero exit status" "${status}" "1"

}

# Run all tests when executed directly (the full suite sources libs first).
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo ""
    echo "========================================="
    echo "Backup History Borg Database Tests"
    echo "========================================="
    echo ""

    borg_db_test_setup

    failed=0
    test_borg_db_latest_archive_is_reported || failed=1
    echo ""
    test_borg_db_missing_repository_is_empty_without_error || failed=1
    echo ""
    test_borg_db_foreign_lines_are_ignored || failed=1
    echo ""
    test_borg_db_unreadable_repository_fails || failed=1
    echo ""

    borg_db_test_teardown

    echo "========================================="
    [[ ${failed} -eq 0 ]] && echo "All tests completed" || echo "Some tests FAILED"
    exit ${failed}
fi
