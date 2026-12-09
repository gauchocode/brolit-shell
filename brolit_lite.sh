#!/usr/bin/env bash
#
# Author: GauchoCode - A Software Development Agency - https://gauchocode.com
# Version: 3.14.14
################################################################################

################################################################################
# Private: Generate a timestamp
#
# Arguments:
#  none
#
# Outputs:
#   timestamp
################################################################################

function _timestamp() {

    date +"%Y-%m-%dT%H:%M:%S"

}

################################################################################
# Private: Read field from json file
#
# Arguments:
#  ${1} = ${json_file}
#  ${2} = ${json_field}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _json_read_field() {

    local json_file="${1}"
    local json_field="${2}"

    local json_field_value

    json_field_value="$(cat "${json_file}" | jq -r ".${json_field}")"

    # Return
    echo "${json_field_value}"

}

################################################################################
# Private: Write field to json file
#
# Arguments:
#  ${1} = ${json_file}
#  ${2} = ${json_field}
#  ${3} = ${json_field_value}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _json_write_field() {

    local json_file="${1}"
    local json_field="${2}"
    local json_field_value="${3}"

    json_field_value="$(jq ".${json_field} = \"${json_field_value}\"" "${json_file}")" && echo "${json_field_value}" >"${json_file}"

    exitstatus=$?
    if [[ ${exitstatus} -eq 0 ]]; then

        return 0

    else

        echo "Error getting value from ${json_field}" && return 1

    fi

}

################################################################################
# Private: Transfor output to json
#
# Arguments:
#  ${1} = ${mode}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _jsonify_output() {

    local mode="${1}"

    # Remove fir parameter
    shift

    # Mode "key-value" example:
    # > echo "key1 value1 key2 value2"
    # {'key1': value1, 'key2': value2}

    if [[ ${mode} == "key-value" ]]; then

        arr=()

        while [ $# -ge 1 ]; do
            arr=("${arr[@]}" "${1}")
            shift
        done

        vars=(${arr[@]})
        len=${#arr[@]}

        printf "{"
        for ((i = 0; i < len; i += 2)); do
            printf "\"${vars[i]}\": \"${vars[i + 1]}\""
            if [ $i -lt $((len - 2)) ]; then
                printf ", "
            fi
        done
        printf "}"
        echo

    else

        # Mode "value-list" example:
        # > echo "value1 value2 value3 value4"
        # [ "value1" "value2" "value3" "value4" ]

        #echo $@

        arr=()

        while [ $# -ge 1 ]; do
            arr=("${arr[@]}" "${1}")
            shift
        done

        vars=(${arr[@]})
        len=${#arr[@]}

        printf "["
        for ((i = 0; i < len; i += 1)); do
            printf "\"${vars[i]}\""
            if [ $i -lt $((len - 1)) ]; then
                printf ", "
            fi
        done
        printf "]"
        echo

    fi

}

################################################################################
# Private: Remove spaces from string
#
# Arguments:
#  ${1} = ${string}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _string_remove_spaces() {

    local string="${1}"

    # Return
    echo "${string//[[:blank:]]/}"

}

################################################################################
# Remove first and last quote (") from a string
#
# Arguments:
#   ${1} = ${string}
#
# Outputs:
#   string
################################################################################

function _string_remove_quotes() {

    local string="${1}"

    local new_string

    new_string="$(sed -e 's/^"//' -e 's/"$//' <<<"$string")"

    # Return
    echo "${new_string}"

}

################################################################################
# Private: Replace /n for space char
#
# Arguments:
#  ${1} = ${string}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _string_replace_newline_with_spaces() {

    local string="${1}"

    # Return
    echo "${string//$'\n'/ }"

}

################################################################################
# Private: Get Domain zone id from cloudflare
#
# Arguments:
#  ${1} = ${zone_name}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _cloudflare_get_zone_id() {

    local zone_name="${1}"

    local zone_id

    # Using globals: ${SUPPORT_CLOUDFLARE_EMAIL} and ${SUPPORT_CLOUDFLARE_API_KEY}

    # Serve repeat lookups from the per-process cache: one API call per
    # distinct root domain per inventory run instead of one per site.
    # NOTE on shell semantics: assignments to this cache only persist when
    # the function runs in the main shell (output redirected to a file, not
    # captured with $(...), which forks and discards the write). Readers in
    # subshells still see previously stored entries. Pair with a prefetch
    # pass (see _sites_directories) rather than relying on incidental hits.
    local cached_zone="${BROLIT_CF_ZONE_CACHE[${zone_name}]:-}"
    if [[ -n "${cached_zone}" && "${cached_zone}" != "__FAILED__" ]]; then
        echo "${cached_zone}" && return 0
    fi
    if [[ "${cached_zone}" == "__FAILED__" ]]; then
        echo "Domain ${zone_name} not found" && return 1
    fi

    # Bounded: an API stall must resolve to "not found" within seconds,
    # never hang the inventory past the worker's SSH budget.
    zone_id="$(curl -s --connect-timeout 5 --max-time 10 -X GET "https://api.cloudflare.com/client/v4/zones?name=${zone_name}" \
        -H "X-Auth-Email: ${SUPPORT_CLOUDFLARE_EMAIL}" \
        -H "X-Auth-Key: ${SUPPORT_CLOUDFLARE_API_KEY}" \
        -H "Content-Type: application/json" | grep -Po '(?<="id":")[^"]*' | head -1)"

    exitstatus=$?
    if [[ ${exitstatus} -eq 0 && ${zone_id} != "" ]]; then

        BROLIT_CF_ZONE_CACHE[${zone_name}]="${zone_id}"

        # Return
        echo "${zone_id}" && return 0

    else

        # Negative cache: a dead API must cost one bounded call per domain,
        # not one per site plus one per per-site retry. The sentinel is never
        # echoed as a zone id (checked explicitly on every read path).
        BROLIT_CF_ZONE_CACHE[${zone_name}]="__FAILED__"

        # Return
        echo "Domain ${zone_name} not found" && return 1

    fi

}

################################################################################
# Private: Get record details from Cloudflare
#
# Arguments:
#   ${1} = ${domain}
#
# Outputs:
#   json file, 1 on error.
################################################################################

function _cloudflare_get_record_details() {

    local domain="${1}"

    local record_name
    local root_domain
    local zone_id
    local record_id

    record_name="${domain}"
    root_domain="$(_get_root_domain "${domain}")"

    zone_id="$(_cloudflare_get_zone_id "${root_domain}")"
    record_id="$(_cloudflare_record_exists "${record_name}" "${zone_id}")"

    exitstatus=$?
    if [[ ${exitstatus} -eq 0 && ${record_id} != "" ]]; then

        # DNS Record Details
        record="$(curl -X GET "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records/${record_id}" \
            -H "X-Auth-Email: ${SUPPORT_CLOUDFLARE_EMAIL}" \
            -H "X-Auth-Key: ${SUPPORT_CLOUDFLARE_API_KEY}" \
            -H "Content-Type: application/json")"

        if [[ ${record} == *"\"success\":false"* || ${record} == "" ]]; then

            # Return
            echo "Get record details failed" && return 1

        else

            # Return JSON
            echo "{ \"cloudflare_data\": ${record} }" && return 0

        fi

    fi

}

################################################################################
# Private: Check if package is installed
#
# Arguments:
#  ${1} = ${package}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _is_pkg_installed() {

    local package="${1}"

    if [[ "$(dpkg-query -W -f='${Status}' "${package}" 2>/dev/null | grep -c "ok installed")" == "1" ]]; then

        # Return
        echo "true" && return 0

    else

        # Return
        echo "false" && return 1

    fi

}

################################################################################
# Private: Check phyton installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _python_check_installed_version() {

    local python_installed_pkg
    local python_installed_version

    # Installed versions
    python_installed_pkg="$(sudo dpkg --list | grep -oh ' python[0-9]\.[0-9] ')"

    if [[ -n ${python_installed_pkg} ]]; then
        # Installed versions
        python_installed_version="$(python3 --version 2>&1)"
        python_installed_version="$(echo "${python_installed_version}" | cut -d " " -f 2 | grep -o '[0-9.]*$')"
        # Return
        echo "{\"name\":\"python\",\"version\":\"${python_installed_version}\",\"default\":\"true\"} , " && return 0
    fi

}

################################################################################
# Private: Check nodejs installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _nodejs_check_installed_version() {

    local nodejs_installed_pkg
    local nodejs_installed_versions

    # Installed versions
    nodejs_installed_pkg="$(which node)"

    if [[ -n ${nodejs_installed_pkg} ]]; then
        # Installed versions
        nodejs_installed_versions="$(node --version 2>&1)"
        nodejs_installed_versions="$(echo "${nodejs_installed_versions}" | cut -d " " -f 2 | grep -o '[0-9.]*$')"
        # Return
        echo "{\"name\":\"nodejs\",\"version\":\"${nodejs_installed_versions}\",\"default\":\"true\"} , " && return 0
    fi

}

################################################################################
# Private: Check php installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _php_check_installed_version() {

    local php_fpm_installed_pkg
    local php_installed_versions

    # Installed versions
    php_fpm_installed_pkg="$(sudo dpkg --list | grep -oh 'php[0-9]\.[0-9]\-fpm')"

    # Grep -oh parameters explanation:
    #
    # -h, --no-filename
    #   Suppress the prefixing of file names on output. This is the default
    #   when there is only  one  file  (or only standard input) to search.
    # -o, --only-matching
    #   Print  only  the matched (non-empty) parts of a matching line,
    #   with each such part on a separate output line.
    #
    # In this case, output example: php7.2-fpm php7.3-fpm php7.4-fpm

    # Extract only version numbers
    php_installed_versions="$(echo -n "${php_fpm_installed_pkg}" | grep -Eo '[+-]?[0-9]+([.][0-9]+)?')"
    # The "tr '\n' ' '" part, will replace /n with space
    # Return example: 7.4 7.2 7.0

    # Check elements number on string
    #count_elements="$(echo "${php_installed_versions}" | wc -w)"

    #if [[ $count_elements != "0" ]]; then
    #
    #    # Remove last space
    #    php_installed_versions="$(_string_remove_spaces "${php_installed_versions}")"
    #
    #fi

    if [[ -n ${php_installed_versions} ]]; then

        for php_v in ${php_installed_versions}; do

            # Default versions
            php_default_version="$(php -v | grep -Eo 'PHP [0-9.].[0-9.]' | cut -d " " -f 2)"

            [[ ${php_default_version} == "${php_v}" ]] && php_default=true || php_default=false

            # Json
            phpv_data="{\"name\":\"php\",\"version\":\"${php_v}\",\"default\":\"${php_default}\"}"
            all_php_data="${all_php_data} , ${phpv_data}"

        done

        # Remove 3 first chars
        all_php_data="${all_php_data:3}"

        # Return
        echo "${all_php_data} , " && return 0

    else

        return 1

    fi

}

################################################################################
# Private: Check mysql installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if mysql is installed, 1 on error.
################################################################################

function _mysql_check_installed_version() {

    local mysql_installed_pkg
    local mysql_installed_version

    # MySQL or MariaDB?
    mysql_installed_pkg="$(apt -qq list mysql-server --installed 2>/dev/null | cut -d "/" -f1)"

    if [[ -n ${mysql_installed_pkg} ]]; then
        # Extract only version numbers
        mysql_installed_version="$(mysql -V | awk -F' ' '{print $3}' | grep -o '[0-9.]*$' | tr '\n' ' ')"

        # Return
        echo "{\"name\":\"${mysql_installed_pkg}\",\"version\":\"${mysql_installed_version}\",\"default\":\"true\"} , " && return 0

    else

        mysql_installed_pkg="$(apt -qq list mariadb-server --installed 2>/dev/null | cut -d "/" -f1)"

        if [[ -n ${mysql_installed_pkg} ]]; then
            # Extract only version numbers
            mysql_installed_version="$(mysql -V | grep -Eo '[+-]?[0-9]+([.][0-9]+)+([.][0-9]+)?-MariaDB' | cut -d "-" -f 1)"

            # Return
            echo "{\"name\":\"${mysql_installed_pkg}\",\"version\":\"${mysql_installed_version}\",\"default\":\"true\"} , " && return 0

        fi

    fi

    # Return
    return 1

}

################################################################################
# Private: Check psql installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if psql is installed, 1 on error.
################################################################################

function _psql_check_installed_version() {

    local psql_installed_pkg
    local psql_installed_version

    # Check if package is installed
    psql_installed_pkg="$(sudo dpkg --list | grep -Eo 'postgresql')"
    if [[ -n ${psql_installed_pkg} ]]; then

        # Installed versions
        psql_installed_version="$(psql --version 2>&1)"
        psql_installed_version="$(echo "${psql_installed_version}" | cut -d " " -f 3 | grep -o '[0-9.]*$')"

        if [[ -n ${psql_installed_version} ]]; then
            # Return
            echo "{\"name\":\"postgresql\",\"version\":\"${psql_installed_version}\",\"default\":\"true\"} , " && return 0
        else

            echo "{\"name\":\"postgresql\",\"version\":\"unknown\",\"default\":\"true\"} , " && return 1

        fi

    else

        return 1

    fi

}

################################################################################
# Private: Check nginx installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if nginx is installed, 1 on error.
################################################################################

function _nginx_check_installed_version() {

    local nginx_installed_version

    # In Proxmox mode, report OpenResty if the VM is reachable
    if [[ "${PROXMOX_MODE}" == "enabled" ]] && [[ -n "${OPENRESTY_VM_IP}" ]]; then
        local openresty_version
        openresty_version="$(ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no "root@${OPENRESTY_VM_IP}" "openresty -v 2>&1" 2>/dev/null | grep -o '[0-9.]\+')"
        if [[ -z "${openresty_version}" && -n "${OPENRESTY_VM_PASS}" ]] && command -v sshpass &>/dev/null; then
            openresty_version="$(sshpass -p "${OPENRESTY_VM_PASS}" ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no "root@${OPENRESTY_VM_IP}" "openresty -v 2>&1" 2>/dev/null | grep -o '[0-9.]\+')"
        fi
        if [[ -n "${openresty_version}" ]]; then
            echo "{\"name\":\"openresty\",\"version\":\"${openresty_version}\",\"default\":\"true\"} , "
            return 0
        fi
    fi

    # Check if package is installed
    nginx_installed_pkg="$(sudo dpkg --list | grep -Eo 'nginx-core')"
    if [[ -n ${nginx_installed_pkg} ]]; then

        # Installed versions
        nginxv="$(nginx -v 2>&1)"
        nginxv="$(_string_remove_spaces "${nginxv}")"
        nginx_installed_version="$(echo "${nginxv}" | cut -d "(" -f 1 | grep -o '[0-9.]*$')"

        if [[ -n ${nginx_installed_version} ]]; then
            # Return
            echo "{\"name\":\"nginx\",\"version\":\"${nginx_installed_version}\",\"default\":\"true\"} , "
        fi

    fi

}

################################################################################
# Private: Check apache installed version
#
# Arguments:
#  none
#
# Outputs:
#   0 if apache is installed, 1 on error.
################################################################################

function _apache_check_installed_version() {

    local apache_installed_version

    # Check if package is installed
    apache2_installed_pkg="$(sudo dpkg --list | grep -Eo 'apache2-bin')"
    if [[ -n ${apache2_installed_pkg} ]]; then

        # Installed versions
        apache_installed_version="$(apache2 -v | awk -F' ' '{print $3}' | grep -o '[0-9.]*$' | tr '\n' ' ' | cut -d " " -f 1)"

        if [[ -n ${apache_installed_version} ]]; then
            # Return
            echo "{\"name\":\"apache2\",\"version\":\"${apache_installed_version}\",\"default\":\"true\"} , "
        fi

    fi

}

################################################################################
# Private: Get date from backup file
#
# Arguments:
#  ${1} = ${backup_file}
#
# Outputs:
#   ${backup_date}.
################################################################################

function _backup_get_date() {

    local backup_file="${1}"

    local backup_date

    backup_date="$(echo "${backup_file}" | grep -Eo '[[:digit:]]{4}-[[:digit:]]{2}-[[:digit:]]{2}')"

    # Return
    echo "${backup_date}"

}

################################################################################
# Private: Get all certbot certificates valid days (cached, runs once)
#
# Runs `certbot certificates` ONCE and caches the output for 6 hours.
# Returns the cached output text.
#
# Outputs:
#   ${certbot_output} - full output of certbot certificates
################################################################################

declare -g _CERTBOT_CACHE_FILE="${BROLIT_LITE_OUTPUT_DIR}/.certbot_all_certs.cache"
declare -g _CERTBOT_CACHE_TIME_FILE="${BROLIT_LITE_OUTPUT_DIR}/.certbot_all_certs.cache_time"
declare -gi _CERTBOT_CACHE_TTL=21600  # 6 hours

function _certbot_all_certs_cache() {

    local cache_age=999999
    local now

    # Check cache validity
    if [[ -f "${_CERTBOT_CACHE_TIME_FILE}" ]]; then
        local cache_time
        cache_time="$(cat "${_CERTBOT_CACHE_TIME_FILE}" 2>/dev/null)"
        now="$(date +%s)"
        cache_age=$(( now - cache_time ))
    fi

    # Return cached output if still valid
    if [[ -f "${_CERTBOT_CACHE_FILE}" && ${cache_age} -lt ${_CERTBOT_CACHE_TTL} ]]; then
        cat "${_CERTBOT_CACHE_FILE}"
        return 0
    fi

    # Run certbot certificates ONCE (all domains)
    local certbot_output
    if [[ "${PROXMOX_MODE}" == "enabled" ]] && [[ -n "${OPENRESTY_VM_IP}" ]]; then
        certbot_output="$(ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=no "root@${OPENRESTY_VM_IP}" "certbot certificates 2>&1" 2>/dev/null)"
        if [[ -z "${certbot_output}" && -n "${OPENRESTY_VM_PASS}" ]] && command -v sshpass &>/dev/null; then
            certbot_output="$(sshpass -p "${OPENRESTY_VM_PASS}" ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=no "root@${OPENRESTY_VM_IP}" "certbot certificates 2>&1" 2>/dev/null)"
        fi
    else
        certbot_output="$(certbot certificates 2>&1)"
    fi

    # Cache the output
    echo "${certbot_output}" > "${_CERTBOT_CACHE_FILE}"
    date +%s > "${_CERTBOT_CACHE_TIME_FILE}"

    echo "${certbot_output}"

}

################################################################################
# Private: Get certbot certificate valid days for a domain (uses cache)
#
# Arguments:
#  ${1} - ${domain}
#
# Outputs:
#   ${cert_days}.
################################################################################

function _certbot_certificate_get_valid_days() {

    local domain="${1}"

    local cert_days
    local certbot_output

    # Use cached certbot output (runs certbot ONCE per invocation, not per domain)
    certbot_output="$(_certbot_all_certs_cache)"

    # Extract VALID: N days for this domain from the cached output
    cert_days="$(echo "${certbot_output}" | awk -v domain="${domain}" '
    /^Certificate Name:/ { current_cert = $0; sub(/^Certificate Name: /, "", current_cert) }
    /Domains:/ { current_domains = $0; sub(/^  Domains: /, "", current_domains) }
    /VALID:/ && (current_cert == domain || index(current_domains, domain) > 0) {
        match($0, /VALID: [0-9]+/, arr)
        if (arr[0] != "") { print substr(arr[0], 8); exit }
    }
    ')"

    # Fallback: try grep if awk didn't find it
    if [[ -z "${cert_days}" ]]; then
        cert_days="$(echo "${certbot_output}" | grep -A5 -E "Certificate Name: ${domain}|Domains:.*${domain}" | grep -Eo 'VALID: [0-9]+' | head -1 | cut -d ' ' -f 2)"
    fi

    if [[ -n ${cert_days} ]]; then

        # Return
        echo "${cert_days}" && return 0

    else

        # Return
        echo "no-cert" && return 1

    fi

}

################################################################################
# Private: Check if domain exists on Cloudflare account
#
# Arguments:
#  ${1} = ${root_domain}
#
# Outputs:
#   true or false.
################################################################################

function _cloudflare_domain_exists() {

    local root_domain="${1}"

    local zone_name
    local zone_id

    zone_id="$(_cloudflare_get_zone_id "${root_domain}")"
    exitstatus=$?
    if [[ ${exitstatus} -eq 0 && ${zone_id} != "" ]]; then

        # Return
        echo "true" && return 0

    else

        # Return
        echo "false" && return 1
    fi

}

################################################################################
# Private: Check if record exists on Cloudflare account
#
# Arguments:
#  ${1} = ${domain}
#  ${2} = ${zone_id}
#
# Outputs:
#   true or false.
################################################################################

function _cloudflare_record_exists() {

    local domain="${1}"
    local zone_id="${2}"

    # Only for better readibility
    record_name="${domain}"

    # Retrieve record_id
    record_id="$(curl -s -X GET "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records?name=${record_name}" -H "X-Auth-Email: ${SUPPORT_CLOUDFLARE_EMAIL}" -H "X-Auth-Key: ${SUPPORT_CLOUDFLARE_API_KEY}" -H "Content-Type: application/json" | grep -Po '(?<="id":")[^"]*')"

    #exitstatus=$?
    [[ -z ${record_id} ]] && return 1

    # Clean output
    record_id="$(echo "${record_id}" | tr -d '\n')"

    # Return
    echo "${record_id}"

}

################################################################################
# Private: Get domain extension from domain
#
# Arguments:
#  ${1} = ${domain}
#
# Outputs:
#   ${domain_ext}
################################################################################

function _get_domain_extension() {

    local domain="${1}"

    local first_lvl
    local next_lvl
    local domain_ext

    # Get first_lvl domain name
    first_lvl="$(cut -d'.' -f1 <<<"${domain}")"

    # Extract first_lvl
    domain_ext=${domain#"$first_lvl."}

    next_lvl="${first_lvl}"

    local -i count=0
    while ! grep --word-regexp --quiet ".${domain_ext}" "${BROLIT_MAIN_DIR}/config/domain_extension-list" && [ ! "${domain_ext#"$next_lvl"}" = "" ]; do

        # Remove next level domain-name
        domain_ext=${domain_ext#"$next_lvl."}
        next_lvl="$(cut -d'.' -f1 <<<"${domain_ext}")"

        count=("$count"+1)

    done

    if grep --word-regexp --quiet ".${domain_ext}" "${BROLIT_MAIN_DIR}/config/domain_extension-list"; then

        domain_ext=.${domain_ext}

        # Return
        echo "${domain_ext}" && return 0

    else

        return 1

    fi

}

################################################################################
# Private: Get subdomain part from domain
#
# Arguments:
#  ${1} = ${domain}
#
# Outputs:
#   ${subdomain_part}
################################################################################

function _get_subdomain_part() {

    local domain="${1}"

    local domain_extension
    local domain_no_ext
    local subdomain_part

    # Get Domain Ext
    domain_extension="$(_get_domain_extension "${domain}")"

    # Check result
    domain_extension_output=$?
    if [[ ${domain_extension_output} -eq 0 ]]; then

        # Remove domain extension
        domain_no_ext=${domain%"$domain_extension"}

        root_domain=${domain_no_ext##*.}${domain_extension}

        if [[ ${root_domain} != "${domain}" ]]; then

            subdomain_part=${domain//.$root_domain/}

            # Return
            echo "${subdomain_part}" && return 0

        else

            # Return
            echo "" && return 0

        fi

    else

        return 1

    fi

}

################################################################################
# Private: Get root domain from domain
#
# Arguments:
#  ${1} = ${domain}
#
# Outputs:
#   ${root_domain}
################################################################################

function _get_root_domain() {

    local domain="${1}"

    local domain_extension
    local domain_no_ext

    # Get Domain Ext
    domain_extension="$(_get_domain_extension "${domain}")"

    # Check result
    domain_extension_output=$?
    if [[ ${domain_extension_output} -eq 0 ]]; then

        # Remove domain extension
        domain_no_ext=${domain%"$domain_extension"}

        root_domain=${domain_no_ext##*.}${domain_extension}

        # Return
        echo "${root_domain}" && return 0

    else

        return 1

    fi

}

################################################################################
# Private: Extract domain extension from domain
#
# Arguments:
#  ${1} = ${domain}
#
# Outputs:
#   ${domain_no_ext}
################################################################################

function _extract_domain_extension() {

    local domain="${1}"

    local domain_no_ext
    local domain_extension
    local domain_extension_output

    domain_extension="$(_get_domain_extension "${domain}")"
    domain_extension_output=$?
    if [[ ${domain_extension_output} -eq 0 ]]; then

        domain_no_ext=${domain%"$domain_extension"}

        # Return
        echo "${domain_no_ext}" && return 0

    else

        return 1

    fi

}

################################################################################
# Private: Get Wordpress config path
#
# Arguments:
#  ${1} = ${dir_to_search}
#
# Outputs:
#   ${find_output}
################################################################################

function _wp_config_path() {

    local dir_to_search="${1}"

    local find_output

    if [[ -n "${dir_to_search}" && -d "${dir_to_search}" ]]; then

        # Find where wp-config.php is. A project can hold more than one (for
        # example a copy under backups/): keep the shallowest, and the first
        # alphabetically on a tie, so the answer is always a single directory.
        find_output="$(find "${dir_to_search}" -name "wp-config.php" | sed 's|/[^/]*$||' | awk -F/ '{ print NF, $0 }' | sort -k1,1n -k2 | head -n 1 | cut -d' ' -f2-)"

        # Check if directory exists
        if [[ -d "${find_output}" ]]; then

            # Return
            echo "${find_output}" && return 0

        else

            return 1

        fi

    else

        echo "Error: Can't get project type, directory '${dir_to_search}' doesn't exist." "false"
        return 1

    fi

}

################################################################################
# Check if project is listed as ignored on config
#
# Arguments:
#   ${1} = ${project}
#
# Outputs:
#   true or false
################################################################################

function _project_is_ignored() {

    local project="${1}" #string

    local ignored="false"

    local ignored_list
    local excluded_projects_array

    IGNORED_PROJECTS_LIST="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.config[].projects[].ignored[]")"

    ignored_list="$(_string_remove_spaces "${IGNORED_PROJECTS_LIST}")"
    ignored_list="$(echo "${ignored_list}" | tr '\n' ',')"

    # String to Array
    IFS="," read -r -a excluded_projects_array <<<"${ignored_list}"
    for i in "${excluded_projects_array[@]}"; do
        :

        [[ ${project} == "${i}" ]] && ignored="true" && break

    done

    # Return
    echo "${ignored}"

}

################################################################################
# Private: Get project type
#
# Arguments:
#   ${1} = ${dir_path}
#
# Outputs:
#   ${project_type}
################################################################################

function _project_get_type() {

    local dir_path="${1}"

    local project_type
    local wp_path
    local laravel

    # TODO: if brolit_conf exists, should check this file and get project type

    # Ensure the directory exists
    if [[ -n ${dir_path} && -d ${dir_path} ]]; then

        # Check for WordPress
        wp_path="$(_wp_config_path "${dir_path}")"
        if [[ -n ${wp_path} ]]; then

            project_type="wordpress"

            # Return
            echo "${project_type}" && return 0

        fi

        # Check for Laravel
        composer="$(find "${dir_path}" -maxdepth 2 -name "composer.json" -type f)"
        if [[ -n ${composer} ]]; then

            laravel="$(cat "${composer}" | grep "laravel/framework")"

            if [[ -n ${laravel} ]]; then

                project_type="laravel"

                # Return
                echo "${project_type}" && return 0

            fi

        fi

        # Check for React by looking for specific react-scripts in package.json
        if [[ -f "${dir_path}/package.json" ]] && grep -q "react-scripts" "${dir_path}/package.json"; then

            project_type="react"

            # Return
            echo "${project_type}" && return 0

        fi

        # Check for Node.js by looking for server.js or app.js files which are common entry points
        if [[ -f "${dir_path}/package.json" && (-f "${dir_path}/server.js" || -f "${dir_path}/app.js") ]]; then

            project_type="nodejs"

            # Return
            echo "${project_type}" && return 0

        fi

        # Check for Python
        if [[ -f "${dir_path}/setup.py" || -f "${dir_path}/Pipfile" || -f "${dir_path}/pyproject.toml" ]]; then

            project_type="python"

            # Return
            echo "${project_type}" && return 0

        fi

        # Check for simple PHP
        if [[ $(find "${dir_path}" -maxdepth 1 -type f -name "*.php" | wc -l) -gt 0 ]]; then

            project_type="php"

            # Return
            echo "${project_type}" && return 0

        fi

        # Check for simple HTML
        if [[ $(find "${dir_path}" -maxdepth 1 -type f -name "*.html" | wc -l) -gt 0 && $(find "${dir_path}" -maxdepth 1 -type f \( -name "*.php" -o -name "*.py" \) | wc -l) -eq 0 ]]; then

            project_type="html"

            # Return
            echo "${project_type}" && return 0

        fi

        # Return
        echo "other" && return 0

    else

        echo "Can't get project type, directory '${dir_path}' doesn't exist."

        return 1

    fi

}

################################################################################
# Private: Get project installation type
#
# Arguments:
#   ${1} = ${dir_path}
#
# Outputs:
#   ${project_installation_type}
################################################################################

function _project_get_install_type() {

    local dir_path="${1}"

    local project_install_type

    if [[ -n ${dir_path} ]]; then

        # docker-compose?
        docker=""
        local entry
        for entry in "${dir_path}"/*/; do
            if [[ -f "${entry}docker-compose.yml" ]] || [[ -f "${entry}docker-compose.yaml" ]]; then
                docker="true"
                break
            fi
        done
        if [[ -f "${dir_path}/docker-compose.yml" ]] || [[ -f "${dir_path}/docker-compose.yaml" ]]; then
            docker="true"
        fi
        if [[ -n ${docker} ]]; then

            project_install_type="docker-compose"

            # Return
            echo "${project_install_type}" && return 0

        else

            # Return
            echo "default" && return 0

        fi

    else

        # TODO: get from brolit project config?

        return 1

    fi

}

################################################################################
# Private: Get project name from domain
#
# Arguments:
#   ${1} = ${project_domain}
#
# Outputs:
#   ${project_type}
################################################################################

function _project_get_name_from_domain() {

    local project_domain="${1}"

    local project_stages
    local possible_project_name

    declare -a possible_project_stages_on_subdomain=("www" "demo" "stage" "test" "beta" "dev")

    # Extract project name from domain
    possible_project_name="$(_extract_domain_extension "${project_domain}")"

    # Remove stage from domain
    for p in "${possible_project_stages_on_subdomain[@]}"; do

        possible_project_name="$(echo "${possible_project_name}" | sed -r "s/${p}.//g")"

    done

    # Remove "-" and replace '.' with '_'
    possible_project_name="$(echo "${possible_project_name}" | sed -r 's/[-]+//g' | sed -r 's/[.]+/_/g')"

    # Return
    echo "${possible_project_name}"

}

################################################################################
# Private: Get project stage from domain
#
# Arguments:
#   ${1} = ${project_domain}
#
# Outputs:
#   ${project_type}
################################################################################

function _project_get_stage_from_domain() {

    local project_domain="${1}"

    local project_stages
    local possible_project_stage

    project_stages="demo stage test beta dev"

    # Trying to extract project stage from domain
    subdomain_part="$(_get_subdomain_part "${project_domain}")"
    possible_project_stage="$(echo "${subdomain_part}" | cut -d "." -f 1)"

    if [[ ${project_stages} != *"${possible_project_stage}"* || ${possible_project_stage} == "" ]]; then

        possible_project_stage="prod"

    fi

    # Return
    echo "${possible_project_stage}"

}

################################################################################
# Get project config
#
# Arguments:
#  ${1} = ${project_path}
#  ${2} = ${config_field}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _project_get_brolit_config_file() {

    local project_path="${1}"

    local project_domain
    local project_config_file

    project_domain="$(basename "${project_path}")"

    # Project config files are named after the full domain (e.g. dashboard.example.tv_conf.json),
    # not the mangled name from _project_get_name_from_domain(). BROLIT_CONFIG_PATH (no "PROJECT")
    # is never defined in this file - the declared global is BROLIT_PROJECT_CONFIG_PATH.
    project_config_file="${BROLIT_PROJECT_CONFIG_PATH}/${project_domain}_conf.json"

    if [[ -e ${project_config_file} ]]; then

        # Return
        echo "${project_config_file}" && return 0

    else

        # Return
        echo "false" && return 1

    fi

}

################################################################################
# Get project config var
#
# Arguments:
#  ${1} = ${project_path}
#  ${2} = ${config_field}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _project_get_brolit_config_var() {

    local project_path="${1}"
    local config_field="${2}"

    local config_value
    local project_config_file

    project_config_file="$(_project_get_brolit_config_file "${project_path}")"

    if [[ ${project_config_file} != "false" ]]; then

        config_value="$(cat "${project_config_file}" | jq -r ".${config_field}")"

        # Return
        echo "${config_value}"

        return 0

    else

        return 1

    fi

}

################################################################################
# Get WordPress config option
#
# Arguments:
#  ${1} = ${project_dir}
#  ${2} = ${wp_option}
#
# Outputs:
#  ${wp_value} if ok, 1 on error.
################################################################################

function _wp_config_get_option() {

    local wp_project_dir="${1}"
    local wp_option="${2}"

    local wp_value

    # Update wp-config.php
    wp_value="$(cat "${wp_project_dir}/wp-config.php" | grep "${wp_option}" | cut -d \' -f 4)"

    exitstatus=$?
    if [[ ${exitstatus} -eq 0 && -n ${wp_value} ]]; then

        # Return
        echo "${wp_value}"

        return 0

    else

        return 1

    fi

}

################################################################################
# Get project config option from env file
#
# Arguments:
#  ${1} = ${file}
#  ${2} = ${variable}
#
# Outputs:
#  ${content} if ok, 1 on error.
################################################################################

function _project_get_config_var() {

    local file="${1}"
    local variable="${2}"

    local content

    [[ ! -f ${file} ]] && return 1

    # Read "${file}"/.env to extract ${variable}
    content="$(grep -oP "^${variable}=\K.*" "${file}")"

    exitstatus=$?
    if [[ ${exitstatus} -eq 0 ]]; then

        content="$(_string_remove_quotes "${content}")"

        # Return
        echo "${content}" && return 0

    else

        return 1

    fi

}

################################################################################
# Get project config file
#
# Arguments:
#  ${1} = ${project_path}
#  ${2} = ${project_type}
#  ${3} = ${project_install_type}
#
# Outputs:
#  ${content} if ok, 1 on error.
################################################################################

function _project_get_config_file() {

    local project_path="${1}"
    local project_type="${2}"
    local project_install_type="${3}"

    if [[ ${project_install_type} == "docker"* ]]; then

        # Get WWW_DATA_DIR value from .env file
        project_dir="$(cat "${project_path}/.env" | grep WWW_DATA_DIR | cut -d "=" -f 2)"

        # Check exitstatus
        exitstatus=$?
        if [[ ${exitstatus} -eq 0 ]]; then

            # Overwrite ${project_path}
            project_path="${PROJECTS_PATH}${project_dir}"

        else

            return 1

        fi

    fi

    [[ ${project_type} == "wordpress" ]] && project_config_file="${project_path}/wp-config.php" || project_config_file="${project_path}/.env"

    if [[ -f "${project_config_file}" ]]; then

        # Return
        echo "${project_config_file}" && return 0

    else

        # Return
        return 1

    fi

}

################################################################################
# Get configured database
#
# Arguments:
#  ${1} = ${project_path}
#  ${2} = ${project_type}
#
# Outputs:
#   ${db_name} if ok, 1 on error.
################################################################################

function _project_get_configured_database() {

    local project_path="${1}"
    local project_type="${2}"
    local project_install_type="${3}"

    local project_config_file
    local database_name
    local wpconfig_path

    # Get project config file
    project_config_file="$(_project_get_config_file "${project_path}" "${project_type}" "${project_install_type}")"

    # Check project config file
    if [[ -n "${project_config_file}" ]]; then

        case ${project_type} in

        wordpress)

            wpconfig_path=$(_wp_config_path "${project_config_file}")

            database_name="$(_wp_config_get_option "${wpconfig_path}" "DB_NAME")"

            # Return
            [[ -z ${database_name} ]] && return 1
            echo "${database_name}" && return 0

            ;;

        laravel)

            database_name="$(_project_get_config_var "${project_config_file}" "DB_DATABASE")"

            # Return
            [[ -z ${database_name} ]] && return 1
            echo "${database_name}" && return 0

            ;;

        php)

            database_name="$(_project_get_config_var "${project_config_file}" "DB_DATABASE")"

            # Return
            [[ -z ${database_name} ]] && return 1
            echo "${database_name}" && return 0

            ;;

        nodejs)

            database_name="$(_project_get_config_var "${project_config_file}" "DB_DATABASE")"

            # Return
            [[ -z ${database_name} ]] && return 1
            echo "${database_name}" && return 0

            ;;

        *)

            echo "no-database" && return 0

            ;;

        esac

    else

        ## Project has database?
        db_status="$(_project_get_config_var "${project_path}" "project[].database[].status")"
        exitstatus=$?
        if [[ ${exitstatus} -eq 0 ]]; then

            if [[ ${db_status} == "disabled" ]]; then
                echo "no-database" && return 0
            else
                ## Get database name
                database_name="$(_project_get_config_var "${project_path}" "project[].database[].config[].name")"

                # Return
                [[ -z ${database_name} ]] && return 1
                echo "${database_name}" && return 0

            fi

        fi

    fi

}

######################### UTILS FOR BROLIT-ADMIN ###############################

################################################################################
# Private: Check if a script is installed as a cron job
#
# Arguments:
#   ${1} = ${script}
#   ${2} = ${cron_file}
#
# Outputs:
#   0 if not found, 1 if found
################################################################################

function _cronjob_check() {

    local script="${1}"
    local cron_file="${2}"

    if [[ -z ${cron_file} ]]; then
        cron_file="/var/spool/cron/crontabs/root"
    fi

    # Command
    grep -qi "${script}" "${cron_file}"

    grep_result=$?
    if [[ ${grep_result} != 0 ]]; then

        # Return JSON
        echo "BROLIT_RESULT => { Cronjob not found }" && return 0

    else
        # Return JSON
        echo "BROLIT_RESULT => { Cronjob found }" && return 1

    fi

}

################################################################################
# Private: Install script as a cron job
#
# Arguments:
#   ${1} = ${script}
#   ${2} = ${scheduled_time}
#
# Outputs:
#   0 if script was installed ok, 1 on error
################################################################################

function _cronjob_install() {

    local script="${1}"
    local scheduled_time="${2}"

    local cron_file

    cron_file="/var/spool/cron/crontabs/root"

    if [[ ! -f ${cron_file} ]]; then

        touch "${cron_file}"
        /usr/bin/crontab "${cron_file}"

    fi

    # Command
    grep -qi "${script}" "${cron_file}"

    grep_result=$?
    if [[ ${grep_result} != 0 ]]; then

        /bin/echo "${scheduled_time} ${script}" >>"${cron_file}"

        # Return JSON
        echo "BROLIT_RESULT => { Cronjob installed }" && return 0

    else

        # Return JSON
        echo "BROLIT_RESULT => { Cronjob already exists }" && return 1

    fi

}

################################################################################
# Private: Get Brolit shell config
#
# Arguments:
#   none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

# Should be deprecated?
function _brolit_shell_config() {

    # Read brolit_conf.json

    ## Netdata subdomain
    netdata_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "PACKAGES.netdata[].status")"
    if [[ ${netdata_status} == "enabled" ]]; then
        netdata_subdomain="$(_json_read_field "${BROLIT_CONFIG_FILE}" "PACKAGES.netdata[].config[].subdomain")"
        netdata_status="true"
    else
        netdata_subdomain="false"
        netdata_status="false"
    fi

    ## Mail notification config
    mail_notification_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.email[].status")"
    if [[ ${mail_notification_status} == "enabled" ]]; then
        mail_notification_config="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.email[].config[].maila")"
        mail_notification_smtp="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.email[].config[].smtp_server")"
        mail_notification_status="true"
    else
        mail_notification_config="false"
        mail_notification_smtp="false"
        mail_notification_status="false"
    fi

    ## Telegram notification config
    telegram_notification_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.telegram[].status")"
    if [[ ${telegram_notification_status} == "enabled" ]]; then
        telegram_notification_status="true"
    else
        telegram_notification_status="false"
    fi

    ## Ntfy notification config
    ntfy_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.ntfy[].status")"
    if [[ ${ntfy_status} == "enabled" ]]; then
        ntfy_status="true"
    else
        ntfy_status="false"
    fi

    ## Discord notification config
    discord_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.discord[].status")"
    if [[ ${discord_status} == "enabled" ]]; then
        discord_webhook="$(_json_read_field "${BROLIT_CONFIG_FILE}" "NOTIFICATIONS.discord[].config[].webhook")"
        discord_status="true"
    else
        discord_webhook="false"
        discord_status="false"
    fi

    ## Dropbox config
    backup_dropbox_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.methods[].dropbox[].status")"
    if [[ ${backup_dropbox_status} == "enabled" ]]; then
        backup_dropbox_status="true"
    else
        backup_dropbox_status="false"
    fi

    ## Borg backup method
    backup_borg_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.methods[].borg[].status")"
    if [[ ${backup_borg_status} == "enabled" ]]; then
        backup_borg_status="true"
    else
        backup_borg_status="false"
    fi

    ## Cloudflare config
    cloudflare_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "DNS.cloudflare[].status")"
    if [[ ${cloudflare_status} == "enabled" ]]; then
        cloudflare_status="true"
    else
        cloudflare_status="false"
    fi

    ## SMTP Server config
    #smtp_status="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.config[].methods[].smtp[].status")"

    # Return JSON part
    echo "\"script_version\": \"${BROLIT_VERSION}\" , \"netdata_url\": \"${netdata_subdomain}\" , \"netdata_status\": \"${netdata_status}\" , \"mail_notif\": \"${mail_notification_config}\" , \"telegram_notif\": \"${telegram_notification_status}\" , \"ntfy_notif\": \"${ntfy_status}\" , \"discord_notif\": \"${discord_status}\" , \"dropbox_enable\": \"${backup_dropbox_status}\" , \"borg_enable\": \"${backup_borg_status}\" , \"cloudflare_enable\": \"${cloudflare_status}\" , \"smtp_server\": \"${mail_notification_smtp}\""

}

################################################################################
# Private: Server disks information
#
# Arguments:
#   none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _server_disks_info() {

    # Return JSON
    df -hP | grep '^/dev' | awk 'BEGIN {printf"\"disks_info\":["}{if($1=="Filesystem")next;if(a)printf",";print"{\"mount\":\""$6"\",\"size\":\""$2"\",\"used\":\""$3"\",\"avail\":\""$4"\",\"use%\":\""$5"\"}";a++;}END{printf"]";}'

}

################################################################################
# Private: Get server info
#
# Arguments:
#   none
#
# Outputs:
#   0 if monit were installed, 1 on error.
################################################################################

function _serverinfo() {

    local distro
    local cpu_cores
    local ram_amount
    local disks_info
    local public_ip
    local public_ipv6
    local local_ip
    local firewall_status

    firewall_status=$(firewall_show_status)

    local_ip="$(ip route get 1 | awk '{print $(NF-2);exit}')"

    # Get public IP (ref: https://www.ipify.org)
    public_ip="$(curl --silent https://api.ipify.org)"
    if [[ -z ${public_ip} ]]; then
        # Alternative method
        public_ip="$(curl --silent http://ipv4.icanhazip.com)"
    else
        # If api.apify.org works, get IPv6 too
        public_ipv6="$(curl --silent 'https://api64.ipify.org')"
    fi

    distro="$(lsb_release -d | awk -F"\t" '{print $2}')"

    # Hardware info
    cpu_cores="$(grep -c "processor" /proc/cpuinfo)"
    ram_amount="$(grep MemTotal /proc/meminfo | cut -d ":" -f 2)"
    ram_amount="$(_string_remove_spaces "${ram_amount}")"
    disks_info="$(_server_disks_info)"

    if [[ -z ${public_ip} ]]; then

        # Return JSON part
        echo "\"server_name\": \"${SERVER_NAME}\" , \"distro\": \"${distro}\" , \"cpu_cores\": \"${cpu_cores}\" , \"ram_avail\": \"${ram_amount}\" , ${disks_info}" , \"firewall_status\": \"${firewall_status}\"

    else

        # Return JSON part
        echo "\"server_name\": \"${SERVER_NAME}\" , \"floating_ip\": \"${local_ip}\" , \"distro\": \"${distro}\" , \"cpu_cores\": \"${cpu_cores}\" , \"ram_avail\": \"${ram_amount}\" , ${disks_info}" , \"firewall_status\": \"${firewall_status}\"

    fi

}

################################################################################
# Private: MySQL databases
#
# Arguments:
#   none
#
# Outputs:
#   ${databases} if ok, 1 on error.
################################################################################

function _mysql_databases() {

    local database
    local databases
    local all_databases
    local database_bl

    # Database blacklist
    database_bl="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.config[].databases[].exclude[]")"

    # Run command
    all_databases="$(mysql -Bse 'show databases')"

    # Check result
    mysql_result=$?
    if [[ ${mysql_result} -eq 0 && ${all_databases} != "error" ]]; then

        for database in ${all_databases}; do
            [[ ${database_bl} != *"${database}"* ]] && databases="${databases} ${database}"
        done

        # Return
        echo "${databases}" && return 0

    else

        # Return
        echo "Error: Something went wrong listing MySQL databases!" && return 1

    fi

}

################################################################################
# Private: Postgresql databases
#
# Arguments:
#   none
#
# Outputs:
#   ${databases} if ok, 1 on error.
################################################################################

function _psql_databases() {

    local database
    local databases
    local all_databases
    local database_bl

    # Database blacklist
    database_bl="$(_json_read_field "${BROLIT_CONFIG_FILE}" "BACKUPS.config[].databases[].exclude[]")"

    # Get PostgreSQL databases
    all_databases="$(sudo -u postgres -i psql --quiet -c "SELECT datname FROM pg_database WHERE datistemplate = false;" -t)"

    # Check result
    psql_result=$?
    if [[ ${psql_result} -eq 0 && ${all_databases} != "error" ]]; then

        for database in ${all_databases}; do
            [[ ${database_bl} != *"${database}"* ]] && databases="${databases} ${database}"
        done

        # Return
        echo "${databases}" && return 0

    else

        # Return
        echo "Error: Something went wrong listing PostgreSQL databases!" && return 1

    fi

}

################################################################################
# Private: Get packages data
#
# Arguments:
#   none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

# JSON FORMAT:
#
# {
#  "webservers":[
#    {"name":"nginx","version":"1.0","default":"true"},
#    {"name":"apache","version":"2.0","default":"false"}
#   ],
# "databases":[
#    {"name":"mysql","version":"1.0","default":"true"},
#    {"name":"mariadb","version":"2.0","default":"false"}
#   ],
# "languages":[
#    {"name":"php","version":"7.4","default":"true"},
#    {"name":"php","version":"7.3","default":"false"}
#    ]
# }

function _packages_get_data() {

    local mysql_v_installed
    local psql_v_installed
    local lang_v_installed
    local python_v_installed
    local php_v_installed
    local nodejs_v_installed
    local all_php_data
    local php_default

    ## webserver
    apache_v_installed="$(_apache_check_installed_version)"
    nginx_v_installed="$(_nginx_check_installed_version)"
    webservers_v_installed="${nginx_v_installed}${apache_v_installed}"
    if [[ -z ${webservers_v_installed} ]]; then
        webservers_v_installed="\"no-webserver\""
    else
        # Remove 3 last chars
        webservers_v_installed="${webservers_v_installed::-3}"
    fi

    ## databases
    mysql_v_installed="$(_mysql_check_installed_version)"
    psql_v_installed="$(_psql_check_installed_version)"
    dbs_v_installed="${mysql_v_installed}${psql_v_installed}"
    if [[ -z ${dbs_v_installed} ]]; then
        # empty
        dbs_v_installed=""
    else
        # Remove 3 last chars
        dbs_v_installed="${dbs_v_installed::-3}"
    fi

    ## languages
    php_v_installed="$(_php_check_installed_version)"
    python_v_installed="$(_python_check_installed_version)"
    nodejs_v_installed="$(_nodejs_check_installed_version)"
    lang_v_installed="${php_v_installed}${python_v_installed}${nodejs_v_installed}"
    if [[ -z ${lang_v_installed} ]]; then
        # empty
        lang_v_installed=""
    else
        # Remove 3 last chars
        lang_v_installed="${lang_v_installed::-3}"
    fi

    # Return JSON part
    echo "\"webservers\":[ ${webservers_v_installed} ], \"databases\": [ ${dbs_v_installed} ], \"languages\": [ ${lang_v_installed} ]"

}

################################################################################
# Private: Sites directories
#
# Arguments:
#   none
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _sites_directories() {

    local site
    local site_path
    local directories
    local all_directories
    local site_cert
    local site_size_du
    local site_size
    local prefetch_tmp
    local prefetch_domain

    ## List only directories
    all_directories="$(find -L "${PROJECTS_PATH}" -maxdepth 1 -mindepth 1 -type d -not -path '*/.*' | sort)"

    # Prefetch unique root-domain zone IDs once, in the main shell (output
    # to a file, never $(...), so the cache writes persist). The per-site
    # lookups below then hit the cache instead of the API one by one; a
    # single stalled call can no longer serialize N timeouts. Failed domains
    # stay cached as failures for the rest of the run.
    prefetch_tmp="$(mktemp)"
    for site_path in ${all_directories}; do
        site="$(basename "${site_path}")"
        if [[ $(_project_is_ignored "${site}") == "false" ]]; then
            prefetch_domain="$(_get_root_domain "${site}")"
            if [[ -n "${prefetch_domain}" && -z "${BROLIT_CF_ZONE_CACHE[${prefetch_domain}]:-}" ]]; then
                _cloudflare_get_zone_id "${prefetch_domain}" >"${prefetch_tmp}" 2>/dev/null || true
            fi
        fi
    done
    rm -f "${prefetch_tmp}"

    for site_path in ${all_directories}; do

        site="$(basename "${site_path}")"

        if [[ $(_project_is_ignored "${site}") == "false" ]]; then

            # Size in MBs. Bounded: under backup I/O load du can crawl for
            # minutes; an unknown size must never become a zero or stall the
            # whole inventory past the worker's SSH budget. The timeout
            # seconds are overridable for isolated tests (default 60).
            site_size_du="$(timeout "${BROLIT_INVENTORY_DU_TIMEOUT:-60}" du --human-readable --block-size=1M --max-depth=0 "${PROJECTS_PATH}/${site}" 2>/dev/null)" || site_size_du=""
            site_size="$(echo "${site_size_du}" | awk '{print $1;}')"
            [[ -z "${site_size}" ]] && site_size="unknown"

            # Project Type
            site_type="$(_project_get_type "${PROJECTS_PATH}/${site}")"

            # Project Installation Type
            install_type="$(_project_get_install_type "${PROJECTS_PATH}/${site}")"

            # Cert
            site_cert="$(_certbot_certificate_get_valid_days "${site}")"

            # Cloudflare
            root_domain="$(_get_root_domain "${site}")"
            site_cf="$(_cloudflare_domain_exists "${root_domain}")"

            # Json
            site_data="{\"name\":\"${site}\" , \"install_type\":\"${install_type}\", \"type\":\"${site_type}\" , \"size\":\"${site_size}\" , \"certificate_days_to_expire\":\"${site_cert}\" , \"domain_on_cloudflare\":\"${site_cf}\"}"

            directories="${directories} , ${site_data}"

        fi

    done

    if [[ ${directories} != "" ]]; then

        # Remove 3 first chars
        directories="${directories:3}"

        # Return
        echo "${directories}" && return 0

    else

        # Return
        echo "\"no-sites\"" && return 0

    fi

}

################################################################################
# Get site backups
#
# Arguments:
#   ${1} = ${chosen_project}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function dropbox_get_site_backups() {

    local chosen_project="${1}"
    local backup_type="${2:-site}"
    local backup_status="${3:-online}"

    local dropbox_chosen_backup_path
    local dropbox_backup_list

    local backup_files

    # Get dropbox backup list
    dropbox_chosen_backup_path="${SERVER_NAME}/projects-${backup_status}/${backup_type}/${chosen_project}"
    # "-hq list" output is columnar ([F]/[D], size, date, filename); keep only the
    # last column (filename) per line instead of word-splitting the whole blob,
    # which would mix size/date/marker tokens in with the filenames.
    dropbox_backup_list="$("${DROPBOX_UPLOADER}" -hq list "${dropbox_chosen_backup_path}" | awk '{print $NF}')"

    for backup_file in ${dropbox_backup_list}; do
        # Append
        backup_files="\"${backup_file}\" , ${backup_files}"
    done

    if [[ -n ${backup_files} ]]; then
        # Remove 3 last chars
        backup_files="${backup_files::-3}"
    else
        backup_files="\"empty-response\""
    fi

    # Return
    echo "${backup_files}" && return 0

}

################################################################################
# Private: Get backup from Dropbox
#
# Arguments:
#   ${1} = ${chosen_project}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function _dropbox_get_backup() {

    local project_domain="${1}"

    local project_name
    local project_db
    local dropbox_site_backup_path
    local dropbox_site_backup_list
    local backup_to_search
    local backup_db
    local backup_date
    local backups_string

    # Reset
    backups_string=''

    [[ -z ${project_domain} ]] && return 1

    # Check if project is ignored
    if [[ $(_project_is_ignored "${project_domain}") == "true" ]]; then
        backup_date="2022-11-14" # Hardcoded date for ignored projects
        backups_string="\"${backup_date}\":{\"files\":\"project-listed-as-ignored\",\"database\":\"project-listed-as-ignored\"}"
    else
        # Extract project name (adjusted to get the second part of the domain)
        project_name="$(echo "${project_domain}" | cut -d'.' -f2)"

        # Get dropbox backup list for site
        dropbox_site_backup_path="${SERVER_NAME}/projects-online/site/${project_domain}"
        dropbox_site_backup_list="$("${DROPBOX_UPLOADER}" -hq list "${dropbox_site_backup_path}" | grep -Eo "${project_domain}_site-files_[[:digit:]]{4}-[[:digit:]]{2}-[[:digit:]]{2}.*")"

        # Array of project types
        local project_types=("prod" "dev" "stage" "test" "beta" "demo")

        for backup_file in ${dropbox_site_backup_list}; do
            backup_date="$(_backup_get_date "${backup_file}")"

            # Loop through possible project types to find the right database
            for project_type in "${project_types[@]}"; do

                project_db="${project_name}_${project_type}"  
                backup_to_search="${project_db}_database_${backup_date}"

                # Search for database backup
                search_backup_db=$("${DROPBOX_UPLOADER}" -hq list "${SERVER_NAME}/projects-online/database/${project_db}/" | grep "${backup_to_search}" | awk '{print $NF}' || ret="$?")
                backup_db="$(basename "${search_backup_db}")"

                if [[ -z ${backup_db} ]]; then

                    search_backup_db=$("${DROPBOX_UPLOADER}" -hq list "${SERVER_NAME}/projects-online/database/${project_name}_dev/" | grep "${backup_to_search}" | awk '{print $NF}' || ret="$?")
                    backup_db="$(basename "${search_backup_db}")"

                fi

                # If we find a valid database backup, stop looking further
                if [[ -n ${backup_db} ]]; then
                    backups_string="${backups_string}\"${backup_date}\":{\"files\":\"${backup_file}\",\"database\":\"${backup_db}\"} , "
                    break
                fi
            done

            # If no valid database is found after checking all types, mark as not-found
            if [[ -z ${backup_db} ]]; then
                backups_string="${backups_string}\"${backup_date}\":{\"files\":\"${backup_file}\",\"database\":\"not-found\"} , "
            fi
        done

        if [[ -n ${backups_string} ]]; then
            # Remove the last 3 characters
            backups_string="${backups_string::-3}"
        fi
    fi

    # Return JSON
    echo "${backups_string}"
}

################################################################################
# Get project backups from Dropbox
#
# Arguments:
#   none
#
# Outputs:
#   json file, 1 on error.
################################################################################

function dropbox_get_sites_backups() {

    local force="${1}"

    local dropbox_chosen_backup_path
    local dropbox_backup_list
    local backup_files

    local backup_type="site"
    local backup_project=""
    local backup_projects=""

    local timestamp

    local json_output_file="${BROLIT_LITE_OUTPUT_DIR}/dropbox_get_sites_backups.json"

    if [[ ${force} == "true" || ! -f "${json_output_file}" ]]; then

        timestamp="$(_timestamp)"

        # Get dropbox backup list
        dropbox_chosen_backup_path="${SERVER_NAME}/projects-online/${backup_type}"
        dropbox_project_backup_list="$("${DROPBOX_UPLOADER}" -hq list "${dropbox_chosen_backup_path}" | awk -F " " '{ print $NF }')"

        for backup_dir in ${dropbox_project_backup_list}; do

            backup_files="$(_dropbox_get_backup "${backup_dir}")"

            if [[ ${backup_dir} != "error" ]]; then
                backup_project="\"${backup_dir}\" : { ${backup_files} }"
            else
                backup_project="\"${backup_dir}\" : ${backup_files}"
            fi

            backup_projects="${backup_project},${backup_projects}"

        done

        if [[ -n ${backup_projects} ]]; then
            backup_projects="${backup_projects::-1}" # Remove last char
        else
            backup_projects="\"empty-response\""
        fi

        # Write JSON file
        echo "{ \"check_date\": \"${timestamp}\", ${backup_projects} }" >"${json_output_file}"


    fi

    # Return JSON
    cat "${json_output_file}"

}

################################################################################
#
# Var declarations
#
################################################################################

## Server Name
declare -g SERVER_NAME="${HOSTNAME}"

## Dirs
declare -g BROLIT_MAIN_DIR
BROLIT_MAIN_DIR=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" &>/dev/null && pwd -P)
declare -g BROLIT_PROJECT_CONFIG_PATH="/etc/brolit"

declare -g BROLIT_CONFIG_FILE=~/.brolit_conf.json

# Per-process Cloudflare zone-id cache for inventory. show_server_data
# resolves one zone per site sequentially; without this, N sites mean N API
# round-trips and a single stalled call (curl had no timeout) hangs the whole
# inventory past the worker's SSH budget. Lives only for the process run.
declare -gA BROLIT_CF_ZONE_CACHE=()

# Keep generated observer output outside immutable release directories. Legacy
# Git-tree installations retain their historical local path until migrated.
if [[ "${BROLIT_MAIN_DIR}" == */brolit-shell/releases/* || "${BROLIT_MAIN_DIR}" == */brolit-shell/current* ]]; then
    declare -g BROLIT_RUNTIME_STATE_DIR="${BROLIT_STATE_DIR:-/var/lib/brolit}"
else
    declare -g BROLIT_RUNTIME_STATE_DIR="${BROLIT_MAIN_DIR}"
fi
export BROLIT_RUNTIME_STATE_DIR
declare -g BROLIT_LITE_OUTPUT_DIR="${BROLIT_RUNTIME_STATE_DIR}/tmp/lite-output"
if [[ "${BROLIT_RUNTIME_STATE_DIR}" != "${BROLIT_MAIN_DIR}" ]]; then
    umask 077
    mkdir -p "${BROLIT_RUNTIME_STATE_DIR}/tmp" "${BROLIT_RUNTIME_STATE_DIR}/log" "${BROLIT_RUNTIME_STATE_DIR}/reports"
    chmod 700 "${BROLIT_RUNTIME_STATE_DIR}" "${BROLIT_RUNTIME_STATE_DIR}/tmp" "${BROLIT_RUNTIME_STATE_DIR}/log" "${BROLIT_RUNTIME_STATE_DIR}/reports" 2>/dev/null || true
    find "${BROLIT_RUNTIME_STATE_DIR}" -type f -exec chmod 600 {} + 2>/dev/null || true
fi
if [[ ! -d ${BROLIT_LITE_OUTPUT_DIR} ]]; then
    mkdir -p "${BROLIT_LITE_OUTPUT_DIR}"
fi

# Cloudflare
declare -g CLF_CONFIG_FILE=~/.cloudflare.conf
if [[ -f ${CLF_CONFIG_FILE} ]]; then
    # shellcheck source=~/.cloudflare.conf
    source "${CLF_CONFIG_FILE}"
    # Declare new global vars from cloudflare config file
    declare -g SUPPORT_CLOUDFLARE_EMAIL="${dns_cloudflare_email}"
    declare -g SUPPORT_CLOUDFLARE_API_KEY="${dns_cloudflare_api_key}"
fi

DPU_CONFIG_FILE=~/.dropbox_uploader
if [[ -f ${DPU_CONFIG_FILE} ]]; then
    # shellcheck source=~/.dropbox_uploader
    source "${DPU_CONFIG_FILE}"
    # Dropbox-uploader directory
    DPU_F="${BROLIT_MAIN_DIR}/tools/third-party/dropbox-uploader"
    # Dropbox-uploader runner
    DROPBOX_UPLOADER="${DPU_F}/dropbox_uploader.sh"

fi

declare -g PROJECTS_PATH
PROJECTS_PATH="$(_json_read_field "${BROLIT_CONFIG_FILE}" "PROJECTS.path")"

# Version. Keep the legacy variables for existing JSON consumers, but source
# the release value from one tracked file instead of maintaining independent
# hardcoded versions in multiple entrypoints.
if [[ -f "${BROLIT_MAIN_DIR}/release/version.env" ]]; then
    # shellcheck disable=SC1090
    source "${BROLIT_MAIN_DIR}/release/version.env"
fi
BROLIT_VERSION="${BROLIT_RELEASE_VERSION:-3.14.2}"
BROLIT_LITE_VERSION="${BROLIT_RELEASE_VERSION:-3.14.2}"

_brolit_dropbox_list() {
    local path="${1}"
    local output status=0
    # UTC times: the listing's time column is otherwise rendered in the caller's timezone.
    output="$(DROPBOX_LIST_UTC=1 timeout 60 "${DROPBOX_UPLOADER}" -q list "${path}" 2>&1)" || status=$?
    if [[ "${status}" -ne 0 ]]; then
        # A project or database path that has never been created is an empty
        # backup set, not a provider outage. Timeouts, auth failures, and
        # transport errors remain failures for the caller to report.
        if grep -Eqi 'not[ _]found|does not exist|no such file|path.*exist' <<<"${output}"; then
            return 0
        fi
        # The uploader reports a missing folder with a generic failure that
        # carries no recognizable message. Distinguish it without trusting
        # text by walking up: if any ancestor lists fine, the original path
        # was never created (empty set, e.g. a per-project database folder
        # with dumps stored under a different name, or a whole database/
        # tree that was never created because no database is uploaded).
        # If no ancestor lists, or an existing ancestor contains the child
        # (it exists but is unreadable), this is a real provider failure.
        # Fail closed in every ambiguous case.
        local probe_path probe_child parent_listing parent_status=0
        local guardians=0
        probe_child="${path%/}"
        probe_path="${probe_child%/*}"
        probe_child="${probe_child##*/}"
        while [[ "${probe_path}" == */* && ${guardians} -lt 4 ]]; do
            guardians=$((guardians + 1))
            parent_listing=""
            parent_status=0
            parent_listing="$(timeout 60 "${DROPBOX_UPLOADER}" -q list "${probe_path}" 2>&1)" || parent_status=$?
            if [[ "${parent_status}" -ne 0 ]]; then
                probe_child="${probe_path##*/}"
                probe_path="${probe_path%/*}"
                continue
            fi
            if awk -v name="${probe_child}" '$NF == name {found=1} END {exit !found}' <<<"${parent_listing}"; then
                break
            fi
            return 0
        done
        printf '%s\n' "${output}" >&2
        return "${status}"
    fi
    printf '%s\n' "${output}"
}

################################################################################
# Upload time (UTC) of a Dropbox listing line
#
# The listing line is "[F] <size> <YYYY-MM-DD;HH:MM:SS> <name>" with the time in
# UTC (see DROPBOX_LIST_UTC in _brolit_dropbox_list). It is Dropbox's
# client_modified, i.e. when the file was uploaded, not when the backup started.
#
# Arguments:
#   ${1} = ${listing_line}
#
# Outputs:
#   "YYYY-MM-DDTHH:MM:SSZ" on stdout, or nothing if the line has no valid time.
################################################################################

function _brolit_dropbox_line_time_utc() {

    local listing_line="${1}"

    local time_field
    # The ';' separator is kept in a variable: it is a command separator inside [[ =~ ]].
    local time_regex='^([0-9]{4}-[0-9]{2}-[0-9]{2});([01][0-9]|2[0-3]):([0-5][0-9]):([0-5][0-9])$'

    time_field="$(echo "${listing_line}" | awk '{print $3;}')"

    if [[ "${time_field}" =~ ${time_regex} ]]; then
        echo "${BASH_REMATCH[1]}T${BASH_REMATCH[2]}:${BASH_REMATCH[3]}:${BASH_REMATCH[4]}Z"
    fi

}

################################################################################
# Private: Storage keys under which a project's database backups may live
#
# The backup writes database archives to projects-online/database/<db_name>,
# so the history report must look there first. The project directory name
# (the domain) is kept as a legacy fallback for older layouts.
#
# Arguments:
#   ${1} = ${project_path}
#   ${2} = ${project_directory}
#
# Outputs:
#   One storage key per line, most specific first.
################################################################################

function _brolit_project_database_storage_keys() {

    local project_path="${1}"
    local project_directory="${2}"

    local project_type project_install_type database_name

    # Without the project directory there is nothing to resolve from
    if [[ ! -d "${project_path}" ]]; then
        echo "${project_directory}"
        return 0
    fi

    project_type="$(_project_get_type "${project_path}")"
    project_install_type="$(_project_get_install_type "${project_path}")"

    database_name="$(_project_get_configured_database "${project_path}" "${project_type}" "${project_install_type}" 2>/dev/null)" || database_name=""

    # "no-database" is a verdict, not a storage key
    if [[ -n "${database_name}" && "${database_name}" != "no-database" ]]; then
        echo "${database_name}"
    fi

    if [[ "${database_name}" != "${project_directory}" ]]; then
        echo "${project_directory}"
    fi

}

################################################################################
# Private: Latest database backup line of a project on Dropbox
#
# Tries each storage key from _brolit_project_database_storage_keys and returns
# the newest archive line of the first key that has one. A provider failure on
# a key is recorded in the error file and does not stop the remaining keys.
#
# Arguments:
#   ${1} = ${dropbox_db_root}   (e.g. HOST/projects-online/database)
#   ${2} = ${project_path}
#   ${3} = ${project_directory}
#   ${4} = ${error_file}        (receives "provider_unavailable" lines)
#
# Outputs:
#   The listing line (size, date and file name); empty when none was found.
################################################################################

function _brolit_dropbox_project_database_line() {

    local dropbox_db_root="${1}"
    local project_path="${2}"
    local project_directory="${3}"
    local error_file="${4}"

    local storage_key db_listing db_line

    while IFS= read -r storage_key; do

        [[ -z "${storage_key}" ]] && continue

        db_listing=""
        if ! db_listing="$(_brolit_dropbox_list "${dropbox_db_root}/${storage_key}")"; then
            printf 'provider_unavailable\n' >> "${error_file}"
            continue
        fi

        db_line="$(printf '%s\n' "${db_listing}" | grep -E '\.tar\.bz2|\.sql|\.gz' | tail -1 || true)"

        if [[ -n "${db_line}" ]]; then
            echo "${db_line}"
            return 0
        fi

    done < <(_brolit_project_database_storage_keys "${project_path}" "${project_directory}")

    return 0

}


_brolit_borg_list() {
    local repo="${1}"
    shift
    local output status=0
    output="$(BORG_RSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15" \
        BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK=yes \
        BORG_RELOCATED_REPO_ACCESS_IS_OK=yes \
        timeout 60 borg list "$@" "${repo}" 2>&1)" || status=$?
    if [[ "${status}" -ne 0 ]]; then
        if grep -Eqi 'does not exist|not found|no such file|repository.*missing' <<<"${output}"; then
            return 0
        fi
        printf '%s\n' "${output}" >&2
        return "${status}"
    fi
    printf '%s\n' "${output}"
}

################################################################################
# Latest database archive of a project in one Borg storage box.
#
# The database dumps live in their own repository, next to the site one:
#   .../projects-online/database/<project>
# with the path and archive names written by the generated borgmatic configs
# (libs/local/borg_database_config.sh). A repository that does not exist is a
# project without database dumps, not a provider failure.
#
# Arguments:
#   ${1} = ${borg_base}  (ssh://user@server:port, no trailing slash)
#   ${2} = ${group}
#   ${3} = ${hostname}
#   ${4} = ${project_directory}
#
# Outputs:
#   The archive name on stdout (empty when there is none). 0 if ok, 1 when
#   the repository could not be read.
################################################################################

function _brolit_borg_project_database_archive() {

    local borg_base="${1}"
    local group="${2}"
    local hostname="${3}"
    local project_directory="${4}"

    local db_repo db_list_raw

    db_repo="${borg_base}/home/applications/${group}/${hostname}/projects-online/database/${project_directory}"

    db_list_raw="$(_brolit_borg_list "${db_repo}" --last 1 --format '{archive}{NL}')" || return 1

    printf '%s\n' "${db_list_raw}" | sed -r "s/\x1B\[[0-9;]*[mG]//g" | grep -F -- "${project_directory}_database-" | tail -n 1 || true

    return 0

}

################################################################################
# Show backups information
#
# Arguments:
#   none
#
# Outputs:
#   json file with backup information
################################################################################

show_backup_information() {

    local timestamp
    local check_date
    local backup_method

    local json_output_file
    local json_config_file="/root/.brolit_conf.json"
    local storage_box_directory="/mnt/storage-box"
    local project_directory_path="/var/www"

    source "${BROLIT_MAIN_DIR}/libs/local/log_and_display_helper.sh"
    source "${BROLIT_MAIN_DIR}/utils/brolit_configuration_manager.sh"
    source "${BROLIT_MAIN_DIR}/libs/local/json_helper.sh"

    # Detect ALL enabled backup methods from config, not just one -- a server
    # can legitimately run more than one destination at once (e.g. Borg to a
    # Storage Box plus Dropbox as a second copy). Scanning only the first
    # match left the other destination's redundancy invisible to any report
    # consumer.
    local dropbox_status borg_status
    local dropbox_provider_error="false" borg_provider_error="false"
    dropbox_status="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].dropbox[].status")"
    borg_status="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].status")"

    local -a backup_methods=()
    [[ "${dropbox_status}" == "enabled" ]] && backup_methods+=("dropbox")
    [[ "${borg_status}" == "enabled" ]] && backup_methods+=("borg")

    # Primary method, kept for consumers still reading the old singular field
    # (same first-enabled priority as before: dropbox, then borg, then none).
    backup_method="${backup_methods[0]:-none}"

    local backup_methods_json
    if [[ "${#backup_methods[@]}" -eq 0 ]]; then
        backup_methods_json="[]"
    else
        backup_methods_json="$(printf '%s\n' "${backup_methods[@]}" | jq -R . | jq -s -c .)"
    fi

    local dropbox_temp_file borg_temp_file dropbox_error_temp_file borg_error_temp_file
    dropbox_temp_file=$(mktemp)
    borg_temp_file=$(mktemp)
    dropbox_error_temp_file=$(mktemp)
    borg_error_temp_file=$(mktemp)

    #######################################
    # DROPBOX BACKUPS
    #######################################
    if [[ " ${backup_methods[*]} " == *" dropbox "* ]]; then
      if [[ -z "${DROPBOX_UPLOADER:-}" || ! -f "${DROPBOX_UPLOADER}" ]]; then
        dropbox_provider_error="true"
      else

        local dropbox_base_path="${HOSTNAME}"

        # List projects that have backups on Dropbox. Use -q (raw byte sizes,
        # not -h human-readable) since the [F] branch below needs an accurate
        # size_bytes straight from this listing, not just the name.
        local dropbox_site_dir="${dropbox_base_path}/projects-online/site"
        local dropbox_listing

        if ! dropbox_listing="$(_brolit_dropbox_list "${dropbox_site_dir}")"; then
            dropbox_provider_error="true"
            dropbox_listing=""
        fi

        if [[ -n "${dropbox_listing}" ]]; then

            while IFS= read -r dropbox_entry_line; do

                [[ -z "${dropbox_entry_line}" ]] && continue

                local entry_type project_directory
                entry_type="$(echo "${dropbox_entry_line}" | awk '{print $1;}')"
                project_directory="$(echo "${dropbox_entry_line}" | awk '{print $NF;}')"

                [[ -z "${project_directory}" ]] && continue
                [[ ! -d "${project_directory_path}/${project_directory}" ]] && continue

                if [[ "${entry_type}" == "[F]" ]]; then

                    # Some projects store a single consolidated backup file
                    # directly under projects-online/site/<project> instead of
                    # a per-project folder with dated site-files/db archives
                    # (e.g. an older/legacy full-site dump). There's nothing to
                    # "list" inside a file -- the previous code tried exactly
                    # that, got no output, and silently left status=unknown,
                    # size_bytes=0 even though the backup itself was fine.
                    # Treat the file entry itself as the (site-only) backup.
                    (
                    local project_json="" entry_size entry_date entry_time_json entry_time_utc
                    entry_size="$(echo "${dropbox_entry_line}" | awk '{print $2;}')"
                    [[ -z "${entry_size}" || ! "${entry_size}" =~ ^[0-9]+$ ]] && entry_size=0
                    entry_date="$(echo "${dropbox_entry_line}" | awk '{print $3;}' | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')"
                    [[ -z "${entry_date}" ]] && entry_date="unknown"
                    entry_time_json=""
                    entry_time_utc="$(_brolit_dropbox_line_time_utc "${dropbox_entry_line}")"
                    [[ -n "${entry_time_utc}" ]] && entry_time_json=", \"files_time_utc\": \"${entry_time_utc}\""

                    project_json="\"${project_directory}\": { \"files\": \"${project_directory}\", \"files_date\": \"${entry_date}\"${entry_time_json}, \"database\": \"empty\", \"database_date\": \"empty\", \"status\": \"success\", \"size_bytes\": ${entry_size} }"
                    echo "${project_json}" >> "${dropbox_temp_file}"
                    ) &

                    continue
                fi

                (
                local last_site_backup last_db_backup backup_date_site backup_date_db
                local site_size=0 db_size=0 backup_size=0 backup_status="unknown"
                local project_json=""
                local site_line db_line site_time_utc db_time_utc site_time_json db_time_json

                # Get last site-files backup. Note: -q only (no -h) so the size column
                # is raw bytes; with -h it would be human-readable and hard to parse.
                local site_listing=""
                if ! site_listing="$(_brolit_dropbox_list "${dropbox_site_dir}/${project_directory}")"; then
                    printf 'provider_unavailable\n' >> "${dropbox_error_temp_file}"
                fi
                site_line="$(printf '%s\n' "${site_listing}" | grep -E 'site-files|tar\.bz2|tar\.gz|\.tgz' | tail -1 || true)"
                last_site_backup="$(echo "${site_line}" | awk '{print $NF;}')"
                site_size="$(echo "${site_line}" | awk '{print $2;}')"
                [[ -z "${site_size}" || ! "${site_size}" =~ ^[0-9]+$ ]] && site_size=0

                if [[ -n "${last_site_backup}" ]]; then
                    backup_date_site=$(echo "${last_site_backup}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')
                else
                    backup_date_site="unknown"
                    last_site_backup="empty"
                fi

                # Get last database backup
                # The backup stores database archives under the database name,
                # not under the project directory (the domain).
                db_line="$(_brolit_dropbox_project_database_line "${dropbox_base_path}/projects-online/database" "${project_directory_path}/${project_directory}" "${project_directory}" "${dropbox_error_temp_file}")"
                last_db_backup="$(echo "${db_line}" | awk '{print $NF;}')"
                db_size="$(echo "${db_line}" | awk '{print $2;}')"
                [[ -z "${db_size}" || ! "${db_size}" =~ ^[0-9]+$ ]] && db_size=0

                if [[ -n "${last_db_backup}" ]]; then
                    backup_date_db=$(echo "${last_db_backup}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')
                else
                    backup_date_db="empty"
                    last_db_backup="empty"
                fi

                backup_size=$((site_size + db_size))
                { [[ "${last_site_backup}" != "empty" ]] || [[ "${last_db_backup}" != "empty" ]]; } && backup_status="success"

                # Upload instants (UTC), only when the listing line carries a valid time.
                site_time_json=""
                site_time_utc="$(_brolit_dropbox_line_time_utc "${site_line}")"
                [[ -n "${site_time_utc}" && "${last_site_backup}" != "empty" ]] && site_time_json=", \"files_time_utc\": \"${site_time_utc}\""
                db_time_json=""
                db_time_utc="$(_brolit_dropbox_line_time_utc "${db_line}")"
                [[ -n "${db_time_utc}" && "${last_db_backup}" != "empty" ]] && db_time_json=", \"database_time_utc\": \"${db_time_utc}\""

                project_json="\"${project_directory}\": { \"files\": \"${last_site_backup}\", \"files_date\": \"${backup_date_site}\"${site_time_json}, \"database\": \"${last_db_backup}\", \"database_date\": \"${backup_date_db}\"${db_time_json}, \"status\": \"${backup_status}\", \"size_bytes\": ${backup_size} }"
                echo "${project_json}" >> "${dropbox_temp_file}"
                ) &

            done <<< "${dropbox_listing}"

            wait
            [[ -s "${dropbox_error_temp_file}" ]] && dropbox_provider_error="true"
        fi

      fi
    fi

    #######################################
    # BORG BACKUPS
    #######################################
    if [[ " ${backup_methods[*]} " == *" borg "* ]]; then

        source "${BROLIT_MAIN_DIR}/libs/borg_storage_controller.sh"
        _brolit_configuration_load_backup_borg "/root/.brolit_conf.json"

        # Get number of Borg configurations
        local borg_configs_count
        borg_configs_count=$(jq '.BACKUPS.methods[].borg[].config | length' "${json_config_file}")

        BACKUP_BORG_GROUP=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].group")

        # Local projects are discovered from the filesystem (same source as the sites listing),
        # so this works non-interactively over SSH without mounting the storage box or relying
        # on borgmatic. For each project we query the last archive in its remote borg repo with:
        #   borg list ssh://user@server:port/./applications/<group>/<host>/projects-online/site/<project>
        if [[ -d "${PROJECTS_PATH}" ]]; then

            # Loop through each Borg configuration until one yields complete data.
            local borg_config_succeeded="false"
            for (( i=0; i<"${borg_configs_count}"; i++ )); do

                : > "${borg_temp_file}"
                : > "${borg_error_temp_file}"

                BACKUP_BORG_USER=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].user")
                BACKUP_BORG_SERVER=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].server")
                BACKUP_BORG_PORT=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].port")

                # Host dir on the storage box. Defaults to the current HOSTNAME; an optional
                # "backup_host" override lets renamed servers (whose history lives under an older
                # hostname) point at it without code changes or slow runtime probing.
                local backup_host
                backup_host="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].backup_host")"
                # _json_read_field returns the literal text "null" (not empty) for a
                # missing/unset field -- jq -r's rendering of JSON null. backup_host is
                # optional and unset on most servers, so without this check every
                # borg query below silently resolves to a nonexistent ".../null/..."
                # repo path instead of falling back to the real hostname.
                [[ -z "${backup_host}" || "${backup_host}" == "null" ]] && backup_host="${HOSTNAME}"

                for project_path in $(find -L "${PROJECTS_PATH}" -maxdepth 1 -mindepth 1 -type d -not -path '*/.*' | sort); do

                    project_directory="$(basename "${project_path}")"

                    # Skip projects listed as ignored on the brolit config
                    if [[ "$(_project_is_ignored "${project_directory}")" == "true" ]]; then
                        continue
                    fi

                    (

                    local project_json=""
                    local last_backup_file=""
                    local borg_list_raw=""
                    local backup_date="unknown"
                    local backup_status="empty"
                    local backup_db="empty"
                    local backup_size=0

                    local borg_repo="ssh://${BACKUP_BORG_USER}@${BACKUP_BORG_SERVER}:${BACKUP_BORG_PORT}/./applications/${BACKUP_BORG_GROUP}/${backup_host}/projects-online/site/${project_directory}"

                    # BORG_RSH keeps ssh non-interactive (BatchMode) and accepts new host keys (TOFU).
                    # Repos are unencrypted (encryption=none), so the two BORG_*_IS_OK flags silence
                    # the confirmation prompts that would otherwise block a non-interactive run.
                    if borg_list_raw="$(_brolit_borg_list "${borg_repo}" --last 1 --format '{archive}{NL}')"; then
                        last_backup_file="$(printf '%s\n' "${borg_list_raw}" | sed -r "s/\x1B\[[0-9;]*[mG]//g" | head -n 1)"
                    else
                        last_backup_file="error"
                        backup_date="unknown"
                        backup_status="error"
                        printf 'provider_unavailable\n' >> "${borg_error_temp_file}"
                    fi

                    if [[ "${backup_status}" != "error" && -n "${last_backup_file}" ]]; then
                        backup_date=$(echo "${last_backup_file}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')
                        backup_status="success"
                        # Original (uncompressed, pre-dedup) size of the last archive, in bytes.
                        local borg_info_raw=""
                        if borg_info_raw="$(BORG_RSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15" \
                            BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK=yes \
                            BORG_RELOCATED_REPO_ACCESS_IS_OK=yes \
                            timeout 60 borg info --json "${borg_repo}::${last_backup_file}" 2>/dev/null)"; then
                            if backup_size="$(printf '%s' "${borg_info_raw}" | jq -er '.archives[0].stats.original_size // 0' 2>/dev/null)" && [[ "${backup_size}" =~ ^[0-9]+$ ]]; then
                                :
                            else
                                backup_size=0
                                backup_status="error"
                                printf 'provider_unavailable\n' >> "${borg_error_temp_file}"
                            fi
                        else
                            backup_size=0
                            backup_status="error"
                            printf 'provider_unavailable\n' >> "${borg_error_temp_file}"
                        fi
                        [[ -z "${backup_size}" || ! "${backup_size}" =~ ^[0-9]+$ ]] && backup_size=0
                    else
                        [[ "${backup_status}" == "error" ]] || last_backup_file="empty"
                    fi

                    # Database dumps are in their own repository (generated borgmatic
                    # database configs, which name the host with HOSTNAME). A failure to
                    # read it fails this storage box, like a failure on the site one.
                    local backup_db_date="empty"
                    local db_archive=""
                    if [[ "${backup_status}" != "error" ]]; then
                        if db_archive="$(_brolit_borg_project_database_archive "ssh://${BACKUP_BORG_USER}@${BACKUP_BORG_SERVER}:${BACKUP_BORG_PORT}" "${BACKUP_BORG_GROUP}" "${HOSTNAME}" "${project_directory}")"; then
                            if [[ -n "${db_archive}" ]]; then
                                backup_db="${db_archive}"
                                backup_db_date="$(echo "${db_archive}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -n 1)"
                                [[ -z "${backup_db_date}" ]] && backup_db_date="unknown"
                                backup_status="success"
                            fi
                        else
                            backup_status="error"
                            printf 'provider_unavailable\n' >> "${borg_error_temp_file}"
                        fi
                    fi

                    project_json="\"${project_directory}\": { \"last_archive\": \"${last_backup_file}\", \"backup_date\": \"${backup_date}\", \"files\": \"${last_backup_file}\", \"database\": \"${backup_db}\", \"database_date\": \"${backup_db_date}\", \"status\": \"${backup_status}\", \"size_bytes\": ${backup_size} }"
                    echo "${project_json}" >> "${borg_temp_file}"

                    ) &
                done

                wait
                if [[ -s "${borg_error_temp_file}" ]]; then
                    borg_provider_error="true"
                elif [[ -s "${borg_temp_file}" ]]; then
                    borg_provider_error="false"
                    borg_config_succeeded="true"
                fi

                # First Borg configuration that yields backup data wins; avoids duplicate
                # entries when more than one storage box is configured.
                if [[ "${borg_config_succeeded}" == "true" ]]; then
                    break
                fi

            done

            [[ "${borg_config_succeeded}" == "true" ]] || : > "${borg_temp_file}"

        fi

    fi

    json_output_file="${BROLIT_LITE_OUTPUT_DIR}/show_backups_information.json"

    if [[ "${#backup_methods[@]}" -le 1 ]]; then
        # Single (or no) destination: unchanged flat shape --
        # projects_backup.<project> = {...}. At most one of the two temp
        # files has content here, so concatenation order doesn't matter.
        local provider_errors_json
        provider_errors_json="$(jq -n --arg dropbox "${dropbox_provider_error}" --arg borg "${borg_provider_error}" '{dropbox: (if $dropbox == "true" then "provider_unavailable" else null end), borg: (if $borg == "true" then "provider_unavailable" else null end)} | with_entries(select(.value != null))')"
        local json_string="{ \"check_date\": \"$(date -u +"%Y-%m-%dT%H:%M:%S")\", \"backup_method\": \"${backup_method}\", \"backup_methods\": ${backup_methods_json}, \"projects_backup\": { "
        while read -r line; do
            [[ -n "${line}" ]] && json_string="${json_string}${line},"
        done < <(cat "${dropbox_temp_file}" "${borg_temp_file}")
        json_string="${json_string%,} }, \"errors\": ${provider_errors_json} }"
        echo "${json_string}" > "${json_output_file}"
    else
        # Multiple destinations enabled: nest each project's entry by method
        # (projects_backup.<project> = { dropbox: {...}, borg: {...} }) so a
        # project backed up by more than one destination reports both instead
        # of one silently overwriting the other. Done with jq, not string
        # concatenation, since both temp files can legitimately contain an
        # entry for the same project key.
        local dropbox_json borg_json provider_errors_json
        dropbox_json="{ $(paste -sd, "${dropbox_temp_file}" 2>/dev/null) }"
        borg_json="{ $(paste -sd, "${borg_temp_file}" 2>/dev/null) }"
        provider_errors_json="$(jq -n --arg dropbox "${dropbox_provider_error}" --arg borg "${borg_provider_error}" '{dropbox: (if $dropbox == "true" then "provider_unavailable" else null end), borg: (if $borg == "true" then "provider_unavailable" else null end)} | with_entries(select(.value != null))')"

        jq -n \
            --arg check_date "$(date -u +"%Y-%m-%dT%H:%M:%S")" \
            --arg backup_method "${backup_method}" \
            --argjson backup_methods "${backup_methods_json}" \
            --argjson dropbox "${dropbox_json}" \
            --argjson borg "${borg_json}" \
            --argjson errors "${provider_errors_json}" \
            '
            def projects_for($method; $data): ($data // {}) | to_entries | map({(.key): {($method): .value}}) | add // {};
            (projects_for("dropbox"; $dropbox)) as $dp |
            (projects_for("borg"; $borg)) as $bp |
            {
                check_date: $check_date,
                backup_method: $backup_method,
                backup_methods: $backup_methods,
                projects_backup: (
                    reduce (($dp | keys_unsorted) + ($bp | keys_unsorted) | unique)[] as $k
                        ({}; .[$k] = (($dp[$k] // {}) * ($bp[$k] // {})))
                ),
                errors: $errors
            }
            ' > "${json_output_file}"
    fi

    rm -f "${dropbox_temp_file}" "${borg_temp_file}" "${dropbox_error_temp_file}" "${borg_error_temp_file}"

    # Return JSON
    cat "${json_output_file}"
}

################################################################################
# Show backup information for a specific domain
#
# Arguments:
#   ${1} = ${project_domain} - Domain to list backups for
#
# Outputs:
#   JSON with all backups for the specified domain
################################################################################

show_backup_information_by_domain() {

    local project_domain="${1}"
    local timestamp
    local backup_method
    local json_output_file
    local json_config_file="/root/.brolit_conf.json"

    source "${BROLIT_MAIN_DIR}/libs/local/log_and_display_helper.sh"
    source "${BROLIT_MAIN_DIR}/utils/brolit_configuration_manager.sh"
    source "${BROLIT_MAIN_DIR}/libs/local/json_helper.sh"

    # Validate domain parameter
    if [[ -z "${project_domain}" ]]; then
        echo '{"error": "Domain parameter required (-D)"}'
        return 1
    fi

    # Detect ALL enabled backup methods (see show_backup_information for why:
    # a server can have more than one destination enabled at once, and only
    # scanning the priority-selected one hid the other's history entirely).
    local dropbox_status borg_status
    dropbox_status="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].dropbox[].status")"
    borg_status="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].status")"

    local -a backup_methods=()
    [[ "${dropbox_status}" == "enabled" ]] && backup_methods+=("dropbox")
    [[ "${borg_status}" == "enabled" ]] && backup_methods+=("borg")
    backup_method="${backup_methods[0]:-none}"

    if [[ "${#backup_methods[@]}" -eq 0 ]]; then
        echo "{\"error\": \"No backup method enabled\", \"domain\": \"${project_domain}\"}"
        return 1
    fi

    local backup_methods_json
    backup_methods_json="$(printf '%s\n' "${backup_methods[@]}" | jq -R . | jq -s -c .)"

    timestamp="$(date -u +"%Y-%m-%dT%H:%M:%S")"

    local dropbox_backups_json="[]"
    local borg_backups_json="[]"
    local dropbox_error="false"
    local borg_error="false"

    #######################################
    # DROPBOX BACKUPS
    #######################################
    if [[ " ${backup_methods[*]} " == *" dropbox "* ]]; then

        if [[ -z "${DROPBOX_UPLOADER}" || ! -f "${DROPBOX_UPLOADER}" ]]; then
            dropbox_error="true"
        else

            local dropbox_base_path="${HOSTNAME}"
            local dropbox_site_dir="${dropbox_base_path}/projects-online/site/${project_domain}"
            local dropbox_db_dir="${dropbox_base_path}/projects-online/database"

            # Get all site backups.  Keep the command status separate from the
            # listing itself so an unavailable provider is not mistaken for a
            # valid empty repository.
            local site_backups
            if ! site_backups="$(_brolit_dropbox_list "${dropbox_site_dir}")"; then
                dropbox_error="true"
            fi

            if [[ "${dropbox_error}" != "true" ]]; then
                # Initialize JSON array
                local backups_json="["
                local first_entry="true"

                # Dropbox uploader emits one listing record per line.  Do not
                # iterate over whitespace-separated tokens: doing so turns
                # file metadata such as "[F]" and numeric size fields into
                # fake backup entries.
                while IFS= read -r site_line; do
                    [[ -z "${site_line}" ]] && continue
                    local backup_file backup_date site_size
                    backup_file="$(echo "${site_line}" | awk '{print $NF;}')"
                    backup_file="$(basename "${backup_file}")"
                    [[ "${backup_file}" == *site-files* || "${backup_file}" == *.tar.bz2 || "${backup_file}" == *.tar.gz || "${backup_file}" == *.tgz ]] || continue
                    site_size="$(echo "${site_line}" | awk '{print $2;}')"
                    [[ -z "${site_size}" || ! "${site_size}" =~ ^[0-9]+$ ]] && site_size=0

                    # Extract date from filename
                    backup_date="$(echo "${backup_file}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')"
                    [[ -z "${backup_date}" ]] && continue

                    # Search for matching database backup
                    local project_name db_backup="empty" db_size=0
                    project_name="$(echo "${project_domain}" | cut -d'.' -f2)"

                    local project_types=("prod" "dev" "stage" "test" "beta" "demo")
                    for project_type in "${project_types[@]}"; do
                        local db_dir="${dropbox_db_dir}/${project_name}_${project_type}"
                        local search_pattern="${project_name}_${project_type}_database_${backup_date}"
                        local found_db
                        local db_listing=""
                        if ! db_listing="$(_brolit_dropbox_list "${db_dir}")"; then
                            dropbox_error="true"
                            found_db=""
                        else
                            found_db="$(printf '%s\n' "${db_listing}" | grep "${search_pattern}" | awk '{print $NF}' | head -1 || true)"
                        fi

                        if [[ -n "${found_db}" ]]; then
                            db_backup="$(basename "${found_db}")"
                            break
                        fi
                    done

                    # Add to JSON array
                    if [[ "${first_entry}" == "true" ]]; then
                        first_entry="false"
                    else
                        backups_json="${backups_json},"
                    fi

                    backups_json="${backups_json}{\"date\":\"${backup_date}\",\"files\":\"${backup_file}\",\"database\":\"${db_backup}\",\"site_bytes\":${site_size}}"
                done <<< "${site_backups}"

                backups_json="${backups_json}]"
                dropbox_backups_json="${backups_json}"
            fi

        fi
    fi

    #######################################
    # BORG BACKUPS
    #######################################
    if [[ " ${backup_methods[*]} " == *" borg "* ]]; then

        source "${BROLIT_MAIN_DIR}/libs/borg_storage_controller.sh"
        _brolit_configuration_load_backup_borg "/root/.brolit_conf.json"

        local borg_configs_count
        borg_configs_count=$(jq '.BACKUPS.methods[].borg[].config | length' "${json_config_file}")

        BACKUP_BORG_GROUP=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].group")

        local backup_host
        backup_host="$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].backup_host")"
        # See show_backup_information()'s identical fallback for why "null" is checked too.
        [[ -z "${backup_host}" || "${backup_host}" == "null" ]] && backup_host="${HOSTNAME}"

        # Try each Borg config. A successful empty listing is authoritative;
        # failures across every configured repository are not.
        local borg_candidate_succeeded="false"
        for (( i=0; i<"${borg_configs_count}"; i++ )); do

            BACKUP_BORG_USER=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].user")
            BACKUP_BORG_SERVER=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].server")
            BACKUP_BORG_PORT=$(_json_read_field "${json_config_file}" "BACKUPS.methods[].borg[].config[${i}].port")

            local borg_repo="ssh://${BACKUP_BORG_USER}@${BACKUP_BORG_SERVER}:${BACKUP_BORG_PORT}/./applications/${BACKUP_BORG_GROUP}/${backup_host}/projects-online/site/${project_domain}"

            # List all archives
            local borg_archives borg_raw
            if borg_raw="$(_brolit_borg_list "${borg_repo}" --format '{archive}{NL}')"; then
                borg_archives="$(printf '%s\n' "${borg_raw}" | sed -r "s/\x1B\[[0-9;]*[mG]//g")"
            else
                continue
            fi

            if [[ -n "${borg_archives}" ]]; then

                local backups_json="["
                local first_entry="true"
                local borg_info_failed="false"

                while IFS= read -r archive; do
                    [[ -z "${archive}" ]] && continue

                    local backup_date backup_size borg_info_raw
                    backup_date="$(echo "${archive}" | grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}')"
                    [[ -z "${backup_date}" ]] && backup_date="unknown"

                    if borg_info_raw="$(BORG_RSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15" \
                        BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK=yes \
                        BORG_RELOCATED_REPO_ACCESS_IS_OK=yes \
                        timeout 60 borg info --json "${borg_repo}::${archive}" 2>/dev/null)"; then
                        backup_size="$(printf '%s' "${borg_info_raw}" | jq -er '.archives[0].stats.original_size // 0' 2>/dev/null || true)"
                        [[ -z "${backup_size}" || ! "${backup_size}" =~ ^[0-9]+$ ]] && backup_size=null
                        if [[ "${backup_size}" == "null" ]]; then
                            borg_error="true"
                            borg_info_failed="true"
                        fi
                    else
                        backup_size=null
                        borg_error="true"
                        borg_info_failed="true"
                    fi

                    if [[ "${first_entry}" == "true" ]]; then
                        first_entry="false"
                    else
                        backups_json="${backups_json},"
                    fi

                    backups_json="${backups_json}{\"date\":\"${backup_date}\",\"archive\":\"${archive}\",\"size_bytes\":${backup_size}}"

                done <<< "${borg_archives}"

                backups_json="${backups_json}]"
                if [[ "${borg_info_failed}" == "true" ]]; then
                    continue
                fi
                borg_backups_json="${backups_json}"
                borg_error="false"
                borg_candidate_succeeded="true"
                break
            else
                borg_backups_json="[]"
                borg_error="false"
                borg_candidate_succeeded="true"
                break
            fi

        done

        [[ "${borg_candidate_succeeded}" != "true" ]] && borg_error="true"

    fi

    local errors_json
    errors_json="$(jq -n --arg dropbox "${dropbox_error}" --arg borg "${borg_error}" \
        '{dropbox: (if $dropbox == "true" then "provider_unavailable" else null end), borg: (if $borg == "true" then "provider_unavailable" else null end)} | with_entries(select(.value != null))')"

    if [[ "${#backup_methods[@]}" -le 1 ]]; then
        # Single destination: unchanged flat shape -- backups: [...].
        local single_backups_json="[]"
        [[ "${backup_method}" == "dropbox" ]] && single_backups_json="${dropbox_backups_json}"
        [[ "${backup_method}" == "borg" ]] && single_backups_json="${borg_backups_json}"
        echo "{\"check_date\":\"${timestamp}\",\"backup_method\":\"${backup_method}\",\"backup_methods\":${backup_methods_json},\"backup_report_version\":2,\"domain\":\"${project_domain}\",\"backups\":${single_backups_json},\"errors\":${errors_json}}"
    else
        # Multiple destinations enabled: backups grouped by method instead of
        # one array implicitly from whichever method used to win priority.
        jq -n \
            --arg check_date "${timestamp}" \
            --arg backup_method "${backup_method}" \
            --argjson backup_methods "${backup_methods_json}" \
            --arg domain "${project_domain}" \
            --argjson dropbox "${dropbox_backups_json}" \
            --argjson borg "${borg_backups_json}" \
            --argjson errors "${errors_json}" \
            '{check_date: $check_date, backup_method: $backup_method, backup_methods: $backup_methods, backup_report_version: 2, domain: $domain, backups: {dropbox: $dropbox, borg: $borg}, errors: $errors}'
    fi
}

################################################################################
# Show firewall status
#
# Arguments:
#   none
#
# Outputs:
#   A json string with ufw status and details.
################################################################################

function firewall_show_status() {

    local ufw_status=""

    # ufw app list, replace space with "-" and "/n" with space
    #ufw_status="$(ufw status | sed -n '1 p' | cut -d " " -f 2 | tr " " "-" | sed -z 's/\n/ /g' | sed -z 's/--//g')"
    ufw_status=$(ufw status | sed 's/\x1b\[[0-9;]*m//g' | awk '/Status:/ {print $2}')

    if [[ ${ufw_status} == "active" ]]; then
        ufw_status="true"
    else
        ufw_status="false"
    fi

    echo "${ufw_status}"

    # Details begins at line 5
    #counter=5
    #ufw_status_line="$(ufw status | sed -n "${counter} p" | cut -d "-" -f 2 | tr " " ";" | sed -z 's/;;//g')"
    #while [ -n "${ufw_status_line}" ]; do
        #ufw_status_line="$(ufw status | sed -n "${counter} p" | cut -d "-" -f 2 | tr " " ";" | sed -z 's/;;//g')"
        #ufw_status_details="${ufw_status_details} ${ufw_status_line}"
        #counter=$(($counter + 1))
    #done

    # String to JSON
    #json_string="$(_jsonify_output "key-value" "ufw-status" "${ufw_status}")"

    #if [[ -n ${ufw_status_details} ]]; then

        #json_string_d="$(_jsonify_output "value-list" "${ufw_status_details}")"

        # Return JSON
        #echo "${json_string},{\"ufw-details\": ${json_string_d}}"

    #else

        # Return JSON
        #echo "${json_string},{\"ufw-details\": \"empty-response\"}"

    #fi

}

################################################################################
# Get project config
#
# Arguments:
#   ${1} = ${project_domain}
#
# Outputs:
#   0 if monit were installed, 1 on error.
################################################################################

# TODO: read all projects configs and return JSON

function read_project_config() {

    local project_domain="${1}"

    local project_config
    local project_config_file

    local timestamp

    timestamp="$(_timestamp)"

    # Project config files are named after the full domain (e.g. dashboard.example.tv_conf.json)
    project_config_file="${BROLIT_PROJECT_CONFIG_PATH}/${project_domain}_conf.json"

    if [[ -f ${project_config_file} ]]; then

        project_config="$(<"${project_config_file}")"

        # Write JSON file
        echo "{ \"${timestamp}\" : ${project_config} }" >"${BROLIT_LITE_OUTPUT_DIR}/read_project_config.json"

        # Return JSON
        cat "${BROLIT_LITE_OUTPUT_DIR}/read_project_config.json"

    else

        # Write JSON file
        echo "{ \"${timestamp}\" : \"no-site-config\" }" >"${BROLIT_LITE_OUTPUT_DIR}/read_project_config.json"

        # Return JSON
        cat "${BROLIT_LITE_OUTPUT_DIR}/read_project_config.json"

    fi

}

################################################################################
# Get app details, return JSON
#
# Arguments:
#   nothing
#
# Outputs:
#   json output with firewall apps details
################################################################################

function firewall_get_apps_details() {

    local timestamp

    # ufw app list, replace space with "-" and "/n" with space
    app_list="$(ufw app list | cut -d ":" -f 2 | tr " " "-" | sed -z 's/\n/ /g' | sed -z 's/--//g')"

    # String to JSON
    json_string="$(_jsonify_output "value-list" "${app_list}")"

    timestamp="$(_timestamp)"

    # Write JSON file
    echo "{ \"check_date\": \"${timestamp}\", \"firewall_apps\": ${json_string} }" > "${BROLIT_LITE_OUTPUT_DIR}/firewall_apps_details.json"

    # Return JSON
    cat "${BROLIT_LITE_OUTPUT_DIR}/firewall_apps_details.json"

}

################################################################################
# List package to upgrade, return JSON
#
# Arguments:
#   ${1} = ${force}
#
# Outputs:
#   json output with packages to upgrade
################################################################################

function list_packages_ready_to_upgrade() {

    local force="${1}"

    local timestamp
    local file_age=999999
    local now

    local json_output_file="${BROLIT_LITE_OUTPUT_DIR}/list_packages_ready_to_upgrade.json"

    # Check file age for TTL (re-run apt only if older than 2 hours)
    if [[ -f "${json_output_file}" ]]; then
        local file_mtime
        file_mtime="$(stat -c %Y "${json_output_file}" 2>/dev/null)"
        now="$(date +%s)"
        file_age=$(( now - file_mtime ))
    fi

    if [[ ${force} == "true" || ! -f "${json_output_file}" ]] && [[ ${file_age} -gt 7200 ]]; then

        # apt commands
        pkgs="$(apt list --upgradable 2>/dev/null | awk -F/ "{print \$1}" | sed -e '1,/.../ d')"

        pkgs="$(_string_replace_newline_with_spaces "${pkgs}")"

        json_string="$(_jsonify_output "value-list" ${pkgs})" #${pkgs} should pass it without quotes to make it works

        timestamp="$(_timestamp)"

        # Write JSON file
        echo "{ \"check_date\": \"${timestamp}\", \"packages_ready_to_upgrade\": ${json_string} }" > "${json_output_file}"
    fi

    # Return JSON
    cat "${json_output_file}"

}

################################################################################
# Mysql get database size
#
# Arguments:
#   $1 - ${database}
#
# Outputs:
#   ${database_size}
################################################################################

function _mysql_get_database_size() {

    local database="${1}"
    local query

    local database_size

    query="SELECT table_schema, (SUM(data_length)+SUM(index_length)) / 1024 / 1024 FROM information_schema.TABLES WHERE table_schema LIKE \"${database}\" GROUP BY table_schema;"

    # Get database size in MBs
    database_size="$(mysql -Bse "${query}")"
    database_size="$(echo "${database_size}" | awk '{ print $2 }')"

    # Round number
    database_size="$(printf "%.2f\n" "${database_size}")"

    echo "${database_size}"

}

################################################################################
# Show server data
#
# Arguments:
#   ${1} - ${force}
#
# Outputs:
#   0 if ok, 1 on error.
################################################################################

function show_server_data() {

    local force="${1}"

    local server_info
    local server_config
    local mysql_databases
    local mysql_databases_json
    local psql_databases
    local psql_databases_json
    local depends_on
    local server_databases
    local server_sites
    local server_pkgs
    local timestamp

    local json_output_file="${BROLIT_LITE_OUTPUT_DIR}/show_server_data.json"

    if [[ ${force} == "true" || ! -f "${json_output_file}" ]]; then

        timestamp="$(_timestamp)"

        server_info="$(_serverinfo)"

        server_config="$(_brolit_shell_config)"

        server_pkgs="$(_packages_get_data)"

        server_sites="$(_sites_directories)"

        [[ "$(_is_pkg_installed "mysql-server")" == "true" || "$(_is_pkg_installed "mariadb-server")" == "true" ]] && mysql_databases="$(_mysql_databases)"

        # Loop Mysql databases
        db_type="mysql"
        for database in ${mysql_databases}; do

            # Get file size
            db_size="$(_mysql_get_database_size "${database}")"

            # TODO
            depends_on="none"

            mysql_databases_json="{\"name\":\"${database}\" , \"type\":\"${db_type}\", \"size\":\"${db_size}\" , \"depends_on\":\"${depends_on}\"},${mysql_databases_json}"

        done

        [[ "$(_is_pkg_installed "postgresql")" == "true" ]] && psql_databases="$(_psql_databases)"

        # Loop Psql databases
        db_type="postgresql"
        for database in ${psql_databases}; do

            # Get file size
            # TODO: should return only number on KBs
            db_size="$(sudo -u postgres -i psql --quiet -c "SELECT pg_size_pretty( pg_database_size('${database}') );" -t)"
            #db_size="$(_psql_get_database_size "${database}")"

            # TODO
            depends_on="none"

            psql_databases_json="{\"name\":\"${database}\" , \"type\":\"${db_type}\", \"size\":\"${db_size}\" , \"depends_on\":\"${depends_on}\"},${psql_databases_json}"

        done

        mysql_databases_json="$(printf "%s" "${mysql_databases_json%,}")"
        psql_databases_json="$(printf "%s" "${psql_databases_json%,}")"

        server_databases="${mysql_databases_json},${psql_databases_json}"
        # Remove last comma
        server_databases="$(printf "%s" "${server_databases%,}")"
        # Remove first comma
        server_databases="$(printf "%s" "${server_databases#,}")"

        # empty
        [[ -z ${server_databases} ]] && server_databases=""

        # Write JSON file
        echo "{ \"check_date\": \"${timestamp}\", \"server_info\": { ${server_info} }, \"server_pkgs\": { ${server_pkgs} }, \"server_config\": { ${server_config} }, \"databases\": [ ${server_databases} ], \"sites\": [ ${server_sites} ] }" >"${json_output_file}"
        # Remove new lines
        echo "$(tr -d "\n\r" <"${json_output_file}")" >"${json_output_file}"

    fi

    # Return JSON
    cat "${json_output_file}"

}

################################################################################
# Retrieve cron jobs
#
# Argments:
#   none
#
# Outputs:
#   JSON array of cron jobs with schedule, command, and type (user or system)
################################################################################
function retrieve_cron_jobs() {

    local cron_jobs
    local user_cron
    local system_cron
    local cron_command

    cron_jobs="["

    user_cron=$(crontab -l 2>/dev/null | grep -v '^\s*#' | grep -v '^\s*$')

    #system_cron=$(grep -v '^\s*#' /etc/crontab /etc/cron.d/* 2>/dev/null | grep -v '^\s*$')

    if [[ ! -z "${user_cron}" ]]; then

        while IFS= read -r cron_line; do
        
            # The command is user text: quotes and backslashes must be escaped or one cron
            # such as `psql -c "VACUUM ..."` makes the whole list invalid JSON, and Admin then
            # keeps stale cron data for good (gaucho-automate01, since 2026-08-12).
            cron_command="$(echo "${cron_line}" | cut -d ' ' -f6- | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g')"
            cron_jobs+="{\"schedule\": \"$(echo "${cron_line}" | awk '{print $1,$2,$3,$4,$5}')\", \"command\": \"${cron_command}\", \"type\": \"user\"},"
        
        done <<< "$user_cron"
    
    fi


    #if [[ ! -z "${system_cron}" ]]; then
        
        #while IFS= read -r cron_line; do

            #clean_schedule=$(echo "${cron_line}" | sed -E 's/^\/etc\/[^:]*://')
            
            #if [[ $(echo "${clean_schedule}" | awk '{print NF}') -ge 6 ]]; then
                
                #cron_jobs+="{\"schedule\": \"$(echo "${clean_schedule}" | awk '{print $1,$2,$3,$4,$5}')\", \"command\": \"$(echo "${clean_schedule}" | awk '{for(i=6;i<=NF;i++) printf $i" "; print ""}')\", \"type\": \"system\"},"
            
            #fi
        
        #done <<< "$system_cron"
    
    #fi


    cron_jobs="${cron_jobs%,}]"

    echo "${cron_jobs}"
}
