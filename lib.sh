# shared helpers, sourced by list.sh and fetch.sh
export USER_AGENT=${USER_AGENT:-"rdf-fetcher (+https://github.com/Rdataflow/rdf-fetcher)"}
RETRIES=${RETRIES:-5}   # attempts per query
BACKOFF=${BACKOFF:-10}  # seconds before first retry, doubles each time ...
MAXBACKOFF=${MAXBACKOFF:-120}  # ... up to this

function tidy { echo -n "${1}" | sed -e 's~^[[:space:]"]*~~' -e 's~[[:space:]"]*$~~' ; }

# sparql <accept> <outfile> : POST the query on stdin once, fail on any HTTP or transfer error
function sparql {
    curl "${ENDPOINT}" -f -sS --compressed --max-time 900 -A "${USER_AGENT}" -X POST \
        -H "Accept: ${1}" -H 'Content-Type: application/sparql-query' --data-binary @- -o "${2}"
}
