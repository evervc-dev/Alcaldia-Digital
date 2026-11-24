# nodo <start|stop|reload> <nombre>...  (API de GNS3 con las credenciales del .env; requiere PID)
nodo() {
  local a=$1 t n id; shift
  t=$(curl -fsS -X POST "$GNS3_URL/v3/access/users/authenticate" -H 'Content-Type: application/json' -d "$(python3 -c 'import json,os;print(json.dumps({"username":os.environ["GNS3_USER"],"password":os.environ["GNS3_PASS"]}))')" | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])') || return 1
  local lista; lista=$(curl -fsS -H "Authorization: Bearer $t" "$GNS3_URL/v3/projects/$PID/nodes") || return 1
  for n in "$@"; do
    id=$(N=$n python3 -c 'import sys,json,os;print(next(x["node_id"] for x in json.load(sys.stdin) if x["name"]==os.environ["N"]))' <<<"$lista") || return 1
    curl -fsS -X POST -H "Authorization: Bearer $t" -H 'Content-Type: application/json' -d '{}' "$GNS3_URL/v3/projects/$PID/nodes/$id/$a" >/dev/null || { echo "! $n: $a falló"; return 1; }
  done
}
