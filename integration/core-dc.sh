#!/usr/bin/env bash
set -euo pipefail
source "${CONTROL_PROJECT_ROOT:?}/lib/control/helpers.sh"

usage() {
    printf 'Usage: bin/control core-dc --limit HOST[,HOST...] [--check]\n' >&2
    exit 2
}

limit=
check=false
while (($#)); do
    case "$1" in
        --limit)
            [[ -z "$limit" && $# -ge 2 && "$2" =~ ^[[:alnum:]_][[:alnum:]_.-]*(,[[:alnum:]_][[:alnum:]_.-]*)*$ ]] || usage
            limit=$2
            shift
            ;;
        --check) check=true ;;
        *) usage ;;
    esac
    shift
done
[[ -n "$limit" ]] || usage

site="$CONTROL_PROJECT_ROOT/.local/core-dc-msi"
playbook="$site/manage-dcs.yml"
if [[ ! -f "$playbook" ]]; then
    printf 'CoreDC MSI site playbook is missing: %s\n' "$playbook" >&2
    exit 1
fi

export ANSIBLE_ROLES_PATH="$site/roles:$CONTROL_PROJECT_ROOT/roles"
args=(--limit "$limit" --forks 1)
if [[ "$check" == true ]]; then
    args+=(--check)
fi
selection=$(ANSIBLE_NOCOLOR=1 ansible-playbook "$playbook" "${args[@]}" --list-hosts)
requested=$(printf '%s\n' "$limit" | tr ',' '\n' | LC_ALL=C sort -u)
targets=$(selected_playbook_hosts <<< "$selection")
if [[ "$targets" != "$requested" ]]; then
    printf 'CoreDC MSI requires the site playbook to match exactly these targets: %s\n' "$limit" >&2
    exit 2
fi

run_playbook_logged core-dc "$playbook" "${args[@]}"
