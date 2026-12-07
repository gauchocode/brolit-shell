#!/usr/bin/env bash
#
# Author: GauchoCode - A Software Development Agency - https://gauchocode.com
# Version: 3.15
#############################################################################
#
# Regression tests for the database lookup of the Dropbox backup history.
#
# The backup stores database archives under projects-online/database/<db_name>.
# The history report used to list projects-online/database/<project directory>
# (the domain), found nothing and reported every database as "empty" while the
# backups were healthy. These tests drive the real helpers with a fake
# dropbox_uploader and a throwaway project tree; nothing touches the network,
# credentials or real configuration.

if ! declare -F _brolit_dropbox_project_database_line >/dev/null 2>&1; then
    TEST_LOADER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd -P)"
    # shellcheck disable=SC1090
    source "${TEST_LOADER_DIR}/../brolit_lite.sh" >/dev/null 2>&1
fi

################################################################################
# Test setup: fake uploader and project tree
#
# Globals:
#   DB_KEY_TEST_DIR, DB_KEY_ERRORS, DROPBOX_UPLOADER
################################################################################

function db_key_test_setup() {

    DB_KEY_TEST_DIR="$(mktemp -d)"
    DB_KEY_ERRORS="${DB_KEY_TEST_DIR}/errors.log"
    : > "${DB_KEY_ERRORS}"

    cat > "${DB_KEY_TEST_DIR}/fake_uploader.sh" <<'FAKE_EOF'
#!/usr/bin/env bash
requested_path="${*: -1}"
case "${requested_path}" in
    HOST/projects-online/database)
        printf '[D] alsina_db  \n[D] legacy.example.com  \n[D] flaky_db  \n'
        exit 0
        ;;
    */projects-online/database/alsina_db)
        printf '[F] 4096 2026-12-06;00:45:49 alsina_db_database_2026-12-06.tar.bz2\n'
        exit 0
        ;;
    */projects-online/database/legacy.example.com)
        printf '[F] 2048 2026-10-12;02:20:18 legacy_database_2026-10-12.tar.bz2\n'
        exit 0
        ;;
    */projects-online/database/flaky_db)
        echo 'Timeout while connecting.'
        exit 1
        ;;
    *)
        echo 'Some error occured. rerun the script with "-d" option.'
        exit 1
        ;;
esac
FAKE_EOF
    chmod +x "${DB_KEY_TEST_DIR}/fake_uploader.sh"
    DROPBOX_UPLOADER="${DB_KEY_TEST_DIR}/fake_uploader.sh"

    # Laravel project whose .env names the database
    db_key_make_laravel "alsina.example.com" "alsina_db"
    db_key_make_laravel "flaky.example.com" "flaky_db"
    db_key_make_laravel "none.example.com" "unbacked_db"
    # Laravel project whose backup still lives under the domain (legacy layout)
    db_key_make_laravel "legacy.example.com" "legacy_db"
    # Directory that is not a recognizable project and has no .env
    mkdir -p "${DB_KEY_TEST_DIR}/www/bare.example.com"

}

function db_key_make_laravel() {

    local domain="${1}" db_name="${2}"
    mkdir -p "${DB_KEY_TEST_DIR}/www/${domain}"
    echo '{"require":{"laravel/framework":"^11.0"}}' > "${DB_KEY_TEST_DIR}/www/${domain}/composer.json"
    printf 'APP_ENV=production\nDB_DATABASE=%s\n' "${db_name}" > "${DB_KEY_TEST_DIR}/www/${domain}/.env"

}

function db_key_test_teardown() {

    rm -rf "${DB_KEY_TEST_DIR}"

}

function db_key_assert_contains() {

    local description="${1}" haystack="${2}" needle="${3}"

    if [[ "${haystack}" != *"${needle}"* ]]; then
        echo "FAILED: ${description}: expected '${needle}' in '${haystack}'"
        return 1
    fi
    echo "PASSED: ${description}"

}

function db_key_assert_empty() {

    local description="${1}" value="${2}"

    if [[ -n "${value}" ]]; then
        echo "FAILED: ${description}: expected empty, got '${value}'"
        return 1
    fi
    echo "PASSED: ${description}"

}

################################################################################
# Tests
################################################################################

function test_db_key_prefers_database_name_over_domain() {

    echo "=== Test: database found under its name, not the domain ==="

    local line keys
    keys="$(_brolit_project_database_storage_keys "${DB_KEY_TEST_DIR}/www/alsina.example.com" "alsina.example.com")"
    db_key_assert_contains "name is tried first" "$(echo "${keys}" | head -1)" "alsina_db" || return 1

    line="$(_brolit_dropbox_project_database_line "HOST/projects-online/database" "${DB_KEY_TEST_DIR}/www/alsina.example.com" "alsina.example.com" "${DB_KEY_ERRORS}")"
    db_key_assert_contains "latest archive is reported" "${line}" "alsina_db_database_2026-12-06.tar.bz2" || return 1
    db_key_assert_empty "no provider error recorded" "$(cat "${DB_KEY_ERRORS}")"

}

function test_db_key_falls_back_to_legacy_domain_layout() {

    echo "=== Test: legacy domain-named folder is still found ==="

    local line
    line="$(_brolit_dropbox_project_database_line "HOST/projects-online/database" "${DB_KEY_TEST_DIR}/www/legacy.example.com" "legacy.example.com" "${DB_KEY_ERRORS}")"
    db_key_assert_contains "legacy archive is reported" "${line}" "legacy_database_2026-10-12.tar.bz2"

}

function test_db_key_missing_everywhere_is_empty_without_error() {

    echo "=== Test: no backup anywhere reads as empty, not as an outage ==="

    : > "${DB_KEY_ERRORS}"
    local line
    line="$(_brolit_dropbox_project_database_line "HOST/projects-online/database" "${DB_KEY_TEST_DIR}/www/none.example.com" "none.example.com" "${DB_KEY_ERRORS}")"
    db_key_assert_empty "no line" "${line}" || return 1
    db_key_assert_empty "no provider error" "$(cat "${DB_KEY_ERRORS}")"

}

function test_db_key_outage_on_name_is_recorded_and_legacy_still_tried() {

    echo "=== Test: outage on the database folder is recorded, fallback continues ==="

    : > "${DB_KEY_ERRORS}"
    local line
    line="$(_brolit_dropbox_project_database_line "HOST/projects-online/database" "${DB_KEY_TEST_DIR}/www/flaky.example.com" "legacy.example.com" "${DB_KEY_ERRORS}")"
    db_key_assert_contains "fallback archive is reported" "${line}" "legacy_database_2026-10-12.tar.bz2" || return 1
    db_key_assert_contains "outage is recorded" "$(cat "${DB_KEY_ERRORS}")" "provider_unavailable"

}

function test_db_key_unrecognized_directory_uses_domain_only() {

    echo "=== Test: directory without a resolvable database uses the domain key ==="

    local keys
    keys="$(_brolit_project_database_storage_keys "${DB_KEY_TEST_DIR}/www/bare.example.com" "bare.example.com")"
    db_key_assert_contains "domain key" "${keys}" "bare.example.com" || return 1
    keys="$(_brolit_project_database_storage_keys "${DB_KEY_TEST_DIR}/www/missing.example.com" "missing.example.com")"
    db_key_assert_contains "missing directory falls back to domain" "${keys}" "missing.example.com"

}

# Run all tests when executed directly (the full suite sources libs first).
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo ""
    echo "========================================="
    echo "Backup History Database Key Tests"
    echo "========================================="
    echo ""

    db_key_test_setup

    failed=0
    test_db_key_prefers_database_name_over_domain || failed=1
    echo ""
    test_db_key_falls_back_to_legacy_domain_layout || failed=1
    echo ""
    test_db_key_missing_everywhere_is_empty_without_error || failed=1
    echo ""
    test_db_key_outage_on_name_is_recorded_and_legacy_still_tried || failed=1
    echo ""
    test_db_key_unrecognized_directory_uses_domain_only || failed=1
    echo ""

    db_key_test_teardown

    echo "========================================="
    [[ ${failed} -eq 0 ]] && echo "All tests completed" || echo "Some tests FAILED"
    exit ${failed}
fi
