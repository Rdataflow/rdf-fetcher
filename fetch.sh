#!/usr/bin/bash
# usage: fetch.sh <graphs.csv> <endpoint>
#
# Graphs are read in chunks of CHUNKSIZE triples. On GraphDB a large OFFSET is slow, so
# graphs with more than SUBJECTS_ABOVE triples (or an unknown count) are instead read by
# SUBJECTCHUNK subjects at a time. Leave SUBJECTS_ABOVE empty to never do that.
set -o pipefail
CHUNKSIZE=${CHUNKSIZE:-2000000}      # halved whenever a query fails, doubled again after GROWAFTER good ones
MINCHUNK=${MINCHUNK:-1000}
GROWAFTER=${GROWAFTER:-5}
SUBJECTS_ABOVE=${SUBJECTS_ABOVE:-}
SUBJECTCHUNK=${SUBJECTCHUNK:-200000} # halved whenever a query fails
MINSUBJECTCHUNK=${MINSUBJECTCHUNK:-10000}
export ENDPOINT=${2:-${ENDPOINT}}
. "$(dirname "$0")/lib.sh"

function base { echo -n "$1" | jq -sRr @uri ; }

# complete <file> : turtle must end with '.', otherwise it was cut off
function complete { tail -c 16 "${1}" | tr -d '[:space:]' | grep -q '\.$' ; }
# empty <file> : no triples, i.e. nothing at all or prefix declarations only
function empty { ! grep -qivE '^[[:space:]]*(@?prefix[[:space:]].*|@?base[[:space:]].*)?$' "${1}" ; }

out=out/$(base "${ENDPOINT}")
mkdir -p "${out}"
cp "${1}" "${out}/index.csv"
failed=0

while IFS="," read -r graph numtriples
do
    export graph=$(tidy "${graph}")
    numtriples=$(tidy "${numtriples}")
    file=${out}/$(base "${graph}").ttl.bz2
    chunk=${file}.chunk
    echo -n "fetching <${graph}> from endpoint ${ENDPOINT} (triples: ${numtriples:-unknown}) "
    : > "${file}.part"
    export offset=0
    tries=0 ; wait=${BACKOFF} ; error= ; got=0 ; good=0

    if [ -n "${SUBJECTS_ABOVE}" ] && [ -n "${graph}" ] && [ "${numtriples:-999999999999}" -gt "${SUBJECTS_ABOVE}" ]
    then
        # n-triples is valid turtle and has one triple per line, so the result can be counted
        bysubject=1 ; query=graph.fetch.subjects.rq ; accept=application/n-triples
        export limit=${SUBJECTCHUNK} ; min=${MINSUBJECTCHUNK}
        echo -n "by subject "
    else
        bysubject= ; query=graph.fetch.offset.rq ; accept=text/turtle
        export limit=${CHUNKSIZE} ; min=${MINCHUNK}
    fi

    while [ -n "${bysubject}" ] || [ -z "${numtriples}" ] || [ ${offset} -lt ${numtriples} ]
    do
        if cat prefix.rq ${query} \
            | envsubst '${graph} ${offset} ${limit}' \
            | sed 's~<>~?g~' \
            | sparql ${accept} "${chunk}" \
            && { empty "${chunk}" || complete "${chunk}" ; }
        then
            if empty "${chunk}" ; then
                [ -n "${bysubject}" ] || [ -z "${numtriples}" ] || error="ended early at offset ${offset}"
                break
            fi
            echo -n .
            [ -z "${bysubject}" ] || got=$(( got + $(grep -c '^[<_]' "${chunk}") ))
            lbzip2 < "${chunk}" >> "${file}.part" || { error="cannot write ${file}.part" ; break ; }
            offset=$(( offset+limit )) ; tries=0 ; wait=${BACKOFF} ; good=$(( good+1 ))
            if [ -z "${bysubject}" ] && [ ${good} -ge ${GROWAFTER} ] && [ ${limit} -lt ${CHUNKSIZE} ] ; then
                limit=$(( limit*2 )) ; [ ${limit} -le ${CHUNKSIZE} ] || limit=${CHUNKSIZE}
                good=0
            fi
        else
            tries=$(( tries+1 )) ; good=0
            if [ ${tries} -ge ${RETRIES} ] ; then error="gave up at offset ${offset}" ; break ; fi
            limit=$(( limit/2 )) ; [ ${limit} -ge ${min} ] || limit=${min}
            echo -n "x"
            sleep ${wait} ; wait=$(( wait*2 )) ; [ ${wait} -le ${MAXBACKOFF} ] || wait=${MAXBACKOFF}
        fi
    done
    rm -f "${chunk}"

    if [ -n "${bysubject}" ] && [ -z "${error}" ] && [ ${got} -ne ${numtriples:-${got}} ] ; then
        # subjects without rdf:type are not seen this way: keep the data, but say so
        mv "${file}.part" "${file%.ttl.bz2}.incomplete.ttl.bz2"
        error="got ${got} of ${numtriples} triples, saved as .incomplete"
    elif [ -z "${error}" ] ; then
        mv "${file}.part" "${file}"
    else
        rm -f "${file}.part"
    fi
    if [ -z "${error}" ] ; then echo ; else echo " FAILED: ${error}" ; failed=$(( failed+1 )) ; fi
done < <( tail -n +2 "${1}" )

[ ${failed} -eq 0 ] || { echo "::error::${failed} graph(s) not fully fetched from ${ENDPOINT}" ; exit 1 ; }
