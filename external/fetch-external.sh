#!/usr/bin/env bash
#
# fetch-external.sh - versao Linux do fetch-external.ps1
#
# Resolve versoes e baixa dependencias externas para .cache.
#
# Requer: curl, jq
#   RHEL / Oracle Linux : sudo dnf install -y jq
#   SLES                : sudo zypper install -y jq
#   Ubuntu / Debian     : sudo apt-get install -y jq
#
# Uso:
#   ./fetch-external.sh --resolve   descobre branch e commit, grava o lock
#   ./fetch-external.sh             baixa conforme o lock
#   ./fetch-external.sh --force     rebaixa sobrescrevendo
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$SCRIPT_DIR/manifest.json"

RESOLVE=0
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --resolve|-r) RESOLVE=1; shift ;;
    --force|-f)   FORCE=1; shift ;;
    --help|-h)
      sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "Argumento desconhecido: $1" >&2; exit 2 ;;
  esac
done

command -v jq   >/dev/null 2>&1 || { echo "ERRO: jq nao encontrado." >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "ERRO: curl nao encontrado." >&2; exit 1; }
[[ -f "$MANIFEST" ]] || { echo "ERRO: manifesto ausente: $MANIFEST" >&2; exit 1; }

LOCK="$SCRIPT_DIR/$(jq -r '.lockFile' "$MANIFEST")"
CACHE="$SCRIPT_DIR/$(jq -r '.policy.cacheDir' "$MANIFEST")"

UA='mssqlserver-solution-explorer'

gh_get() {
  curl -fsSL -H "User-Agent: $UA" -H 'Accept: application/vnd.github+json' "$1"
}

# ---------------------------------------------------------------- resolve ---
if [[ $RESOLVE -eq 1 ]]; then
  echo "Resolvendo versoes via API do GitHub..."

  lock_tmp="$(mktemp)"
  echo '[]' > "$lock_tmp"
  trap 'rm -f "$lock_tmp" "${lock_tmp}.new"' EXIT

  while IFS=$'\t' read -r id origin mode branch; do
    [[ -z "$id" ]] && continue

    if [[ "$mode" == "manual" ]]; then
      echo "SKIP  $id - instalacao manual"
      continue
    fi

    if [[ "$origin" != https://github.com/* ]]; then
      echo "SKIP  $id - origem nao e repositorio GitHub"
      continue
    fi

    repo="${origin#https://github.com/}"
    repo="${repo%/}"

    if ! info="$(gh_get "https://api.github.com/repos/$repo" 2>/dev/null)"; then
      echo "ERRO  $id - falha ao consultar $repo" >&2
      continue
    fi

    # branch declarada no manifesto tem precedencia sobre a default do repo
    [[ -z "$branch" ]] && branch="$(jq -r '.default_branch' <<<"$info")"

    commit="$(gh_get "https://api.github.com/repos/$repo/commits/$branch" 2>/dev/null \
              | jq -r '.sha // empty')" || true

    if [[ -z "$commit" ]]; then
      echo "ERRO  $id - commit vazio para branch $branch" >&2
      continue
    fi

    jq --arg id "$id" --arg br "$branch" --arg sha "$commit" --arg dt "$(date +%F)" \
       '. + [{id:$id, branch:$br, commit:$sha, resolvedAt:$dt}]' \
       "$lock_tmp" > "${lock_tmp}.new" && mv "${lock_tmp}.new" "$lock_tmp"

    echo "PIN   $id -> $branch @ ${commit:0:8}"
  done < <(jq -r '.dependencies[]
                 | select(.deploy.mode != "manual")
                 | [.id, .origin, .deploy.mode, (.branch // "")] | @tsv' "$MANIFEST")

  jq -n --slurpfile d "$lock_tmp" --arg dt "$(date +%F)" \
     '{lockVersion:1, resolvedAt:$dt, dependencies:$d[0]}' > "$LOCK"

  echo
  echo "Lock gravado: $LOCK"
  echo "Proximo passo: $SCRIPT_DIR/fetch-external.sh"
  exit 0
fi

# --------------------------------------------------------------- download ---
[[ -f "$LOCK" ]] || { echo "ERRO: lock ausente. Rode $0 --resolve" >&2; exit 1; }

mkdir -p "$CACHE"

fetched=0
skipped=()

while IFS=$'\t' read -r id origin mode redistribution; do
  [[ -z "$id" ]] && continue

  if [[ "$mode" == "manual" ]]; then
    skipped+=("$id - instalacao manual")
    continue
  fi

  case "$redistribution" in
    permissive|copyleft) ;;
    *) skipped+=("$id - licenca: $redistribution"); continue ;;
  esac

  sha="$(jq -r --arg id "$id" \
        '.dependencies[]? | select(.id==$id) | .commit // empty' "$LOCK")"

  if [[ -z "$sha" ]]; then
    skipped+=("$id - ausente no lock. Rode --resolve")
    continue
  fi

  mkdir -p "$CACHE/$id"

  while read -r asset; do
    [[ -z "$asset" ]] && continue
    out="$CACHE/$id/$asset"

    if [[ -f "$out" && $FORCE -eq 0 ]]; then
      echo "SKIP  $id/$asset ja existe"
      continue
    fi

    url="${origin%/}/raw/$sha/$asset"

    if curl -fsSL -H "User-Agent: $UA" -o "$out" "$url"; then
      echo "OK    $id/$asset ($(du -h "$out" | cut -f1))"
      fetched=$((fetched + 1))
    else
      rm -f "$out"
      echo "ERRO  $id/$asset - falha no download" >&2
    fi
  done < <(jq -r --arg id "$id" \
           '.dependencies[] | select(.id==$id) | .assets[]' "$MANIFEST")

done < <(jq -r '.dependencies[]
               | [.id, .origin, .deploy.mode, .license.redistribution] | @tsv' "$MANIFEST")

echo
echo "Baixados: $fetched"
echo "Cache:    $CACHE"

if [[ ${#skipped[@]} -gt 0 ]]; then
  echo "Ignorados: ${#skipped[@]}"
  printf '  %s\n' "${skipped[@]}"
fi

echo
echo "Proximo passo: solution enjoy!"

