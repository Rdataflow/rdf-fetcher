#!/usr/bin/bash
# usage: list.sh <endpoint> <full|default|typed> > graphs.csv
#   full    : graphs and counts in one query (scans the whole store)
#   default : same, for stores where data sits in the default graph
#   typed   : list graphs first, then count each one. For stores with a query time limit.
#             Only sees graphs holding at least one rdf:type triple.
set -o pipefail
cd "$(dirname "$0")"
ENDPOINT=${1:?endpoint missing}
MODE=${2:-full}
. ./lib.sh
tmp=$(mktemp) ; trap 'rm -f "${tmp}"' EXIT

# query <file> : run query with bounded retries, result in ${tmp}
function query {
    local try wait=${BACKOFF}
    for (( try=1; try<=RETRIES; try++ )) ; do
        envsubst '${graph}' < "${1}" | sparql text/csv "${tmp}" && [ -s "${tmp}" ] && return 0
        echo "attempt ${try}/${RETRIES} failed: ${1} ${graph}" >&2
        [ ${try} -lt ${RETRIES} ] && sleep ${wait}
        wait=$(( wait*2 ))
    done
    return 1
}

case ${MODE} in
    full)    query graph.count.rq && cat "${tmp}" ;;
    default) query defaultgraph.count.rq && cat "${tmp}" ;;
    typed)
        query graph.list.rq || exit 1
        mapfile -t graphs < <( tail -n +2 "${tmp}" )
        [ ${#graphs[@]} -gt 0 ] || { echo "no graphs found" >&2 ; exit 1 ; }
        echo "g,count"
        for g in "${graphs[@]}" ; do
            export graph=$(tidy "${g}")
            [ -n "${graph}" ] || continue
            count=
            # an unknown count is fine: fetch.sh then reads until the first empty chunk
            RETRIES=2 query graph.count.single.rq && count=$(tidy "$(sed -n 2p "${tmp}")")
            echo "${graph},${count}"
        done | { read -r header ; echo "${header}" ; sort -t, -k2,2n ; } ;;
    *) echo "unknown mode ${MODE}" >&2 ; exit 2 ;;
esac
