#!/usr/bin/env bash
# Publish the current state of this directory to footloose.info
#
#   ./deploy.sh "Add 3 books"            stamp changed pages with dt-updated
#   ./deploy.sh --minor "Fix typo"       don't touch dt-updated
#
# New pages: copy templates/page.html, replace __TITLE__, write the content.
# `git add` it, then deploy: the script fills in the URL and dt-published,
# and adds the page to the h-feed on index.html.
#
# Only files git already tracks (or that you've staged) are deployed. Untracked
# files that aren't in .gitignore are listed, not added.
set -euo pipefail

cd "$(dirname "$0")"

SITE="https://footloose.info"
FEED="index.html"

minor=false
if [[ "${1:-}" == "--minor" ]]; then
  minor=true
  shift
fi
msg="${1:-Update site}"

if [[ ! -f CNAME ]]; then
  echo "error: CNAME file is missing - the custom domain will break. Aborting." >&2
  exit 1
fi

untracked=$(git ls-files --others --exclude-standard)
if [[ -n "$untracked" ]]; then
  echo "== not added (git add them to deploy, or .gitignore them) =="
  printf '%s\n' "$untracked" | sed 's/^/  /'
  echo
fi

if git diff --quiet && git diff --cached --quiet; then
  echo "Nothing to deploy - no changes to tracked files."
  exit 0
fi

now=$(date -Iseconds)            # 2026-12-14T10:00:00-05:00
human=$(date '+%B %-d, %Y')      # December 14, 2026

# Escape a path for use inside a sed regex.
re_escape() { printf '%s' "$1" | sed 's/[.[\*^$/]/\\&/g'; }

# Set dt-updated in a block of lines: replace the existing one, or add one
# right after dt-published. $2 is an optional sed address range.
stamp_updated() {
  local file=$1 range=${2:-}
  local tag="<time class=\"dt-updated\" datetime=\"$now\" hidden>$human</time>"
  if sed -n "${range}p" "$file" | grep -q 'class="dt-updated"'; then
    sed -i -E "${range}s|<time class=\"dt-updated\"[^>]*>[^<]*</time>|$tag|" "$file"
  else
    sed -i -E "${range}s|^([[:space:]]*)(<time class=\"dt-published\"[^>]*>[^<]*</time>)|\1\2\n\1$tag|" "$file"
  fi
}

git add -u

stamped=()
while IFS= read -r -d '' path; do
  [[ "$path" == "$FEED" || "$path" == templates/* ]] && continue
  [[ -f "$path" ]] || continue
  grep -q 'class="h-entry"' "$path" || continue

  if grep -q '__TITLE__' "$path"; then
    echo "error: $path still has a __TITLE__ placeholder. Aborting." >&2
    exit 1
  fi

  feed_range="\|href=\"/$(re_escape "$path")\"|,\|</article>|"

  if grep -q 'class="dt-published" datetime="DRAFT"' "$path"; then
    # New page: first publish.
    sed -i -E \
      -e "s|__URL__|$SITE/$path|g" \
      -e "s|<time class=\"dt-published\" datetime=\"DRAFT\"([^>]*)>[^<]*</time>|<time class=\"dt-published\" datetime=\"$now\"\1>$human</time>|" \
      "$path"

    if ! grep -q "href=\"/$path\"" "$FEED"; then
      title=$(sed -n 's|.*<title>\(.*\)</title>.*|\1|p' "$path" | head -n1)
      entry=$(mktemp)
      cat > "$entry" <<EOF
  <article class="h-entry">
    <a class="u-url p-name" href="/$path">$title</a>
    <time class="dt-published" datetime="$now" hidden>$human</time>
    <a class="p-author h-card" href="$SITE/" hidden>Mike Ellery</a>
  </article>
EOF
      sed -i "/<section class=\"h-feed\">/,/<\/section>/{/<h2 class=\"p-name\"[^>]*>/r $entry
}" "$FEED"
      rm -f "$entry"
    fi
    stamped+=("published  $path")

  elif ! $minor && git diff --cached --quiet --diff-filter=M -- "$path"; then
    : # not a modification of an existing file (e.g. a new page without the template)

  elif ! $minor; then
    stamp_updated "$path"
    if grep -q "href=\"/$path\"" "$FEED"; then
      stamp_updated "$FEED" "$feed_range"
    fi
    stamped+=("updated    $path")
  fi
done < <(git diff --cached --name-only -z --diff-filter=AM -- '*.html')

if (( ${#stamped[@]} )); then
  echo "== stamped ($now) =="
  printf '  %s\n' "${stamped[@]}"
  echo
  git add -u
fi

git status --short --untracked-files=no
git commit -m "$msg"
git push

echo
echo "Pushed. GitHub Pages usually goes live within a minute."
echo "Check status: ./status.sh"
