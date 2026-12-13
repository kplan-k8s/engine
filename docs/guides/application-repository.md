# The application specs repository

How to set up the repository with your instances (`kplan.yaml`, `main.k` and lock files per
application) for updates: Renovate proposes new versions of packages and platforms, and a
workflow adds the lock files and comments on what changed. The [service owner
tutorial](../tutorials/service-owner.md) shows the repository's content.

## Renovate

[Renovate](https://docs.renovatebot.com/) proposes new versions in pull requests. KPlan's
`kplan.yaml` needs a rule of its own in `renovate.json`; registries are read like those of
container images:

```json
{
  "customManagers": [{
    "customType": "regex",
    "managerFilePatterns": ["/(^|/)kplan\\.yaml$/"],
    "matchStrings": ["(package|platform):\\s*\\{\\s*type:\\s*oci,\\s*url:\\s*(?<depName>[^,\\s]+),\\s*version:\\s*(?<currentValue>[^,\\s}]+)"],
    "datasourceTemplate": "docker",
    "versioningTemplate": "loose"
  }],
  "packageRules": [{
    "matchDatasources": ["docker"],
    "matchPackageNames": ["/(^|/)renovate/renovate$/", "/(^|/)renovatebot/renovate$/"],
    "matchUpdateTypes": ["minor", "patch"],
    "automerge": true
  }],
  "gitIgnoredAuthors": ["41898282+github-actions[bot]@users.noreply.github.com", "gitea-actions@noreply.localhost"]
}
```

- `packageRules` (optional) merges minor and patch updates of Renovate's own image once the
  checks pass; updates of packages and platforms wait for review.
- `gitIgnoredAuthors` lists the authors of the workflow's "Lock files" commits, so that Renovate
  keeps updating its pull requests.
- Renovate does not propose release candidates (`2.0.23-rc.1`); a test environment's repository
  opts in with `"ignoreUnstable": false`.

## The lock workflow

A pull request that changes a version needs the new lock file, or Argo CD refuses to render the
application. The workflow resolves the directories whose `kplan.yaml` the pull request changes,
with the applications below them, commits the lock files, and comments on the pull request:

- **Not rendered**: the applications that don't render with the new versions, each with its
  error, e.g. `attribute "size" of Config is required`. The check fails and no lock file is
  committed; change the application's `main.k` in the pull request.
- **What changed for the instances**: per new package version, the release notes of its images
  and the parts of `kplan describe` that changed (metadata, storage requirements, custom
  resource handlers, configuration schemas). Changes inside the package's code are not shown;
  its author reports those.

A pull request whose package versions change nothing for the instances gets no comment.

### On GitHub

`.github/workflows/lock.yml`; it needs read access to the registries:

```yaml
name: lock
on: pull_request   # every pull request: a required check must report on each (see below)
permissions:
  contents: write
  pull-requests: write
jobs:
  resolve:
    if: github.event.pull_request.head.repo.full_name == github.repository
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ github.head_ref }}
          fetch-depth: 0
          token: ${{ secrets.LOCK_TOKEN || github.token }}
      - name: Install kcl and kplan, from the image of the Argo CD plugin
        run: |
          id=$(docker create ghcr.io/kplan-k8s/cmp:0.12.2)
          sudo docker cp "$id:/usr/local/bin/kcl" /usr/local/bin/kcl
          sudo docker cp "$id:/usr/local/bin/kplan" /usr/local/bin/kplan
          docker rm "$id" >/dev/null
      - name: Resolve and render
        env:
          BASE: ${{ github.base_ref }}
        run: |
          [ -n "$BASE" ] || { echo "the event names no base branch"; exit 1; }
          git fetch -q origin "$BASE"
          dirs=$(git diff --name-only --diff-filter=d FETCH_HEAD...HEAD -- '*kplan.yaml' | xargs -r -n1 dirname | LC_ALL=C sort -u |
            awk '{ for (i = 1; i <= n; i++) if (k[i] == "." || index($0, k[i] "/") == 1) next; k[++n] = $0; print }')
          echo "specs changed in: ${dirs:-none}"
          echo "$dirs" > /tmp/kplan-dirs
          # a failure is reported on the pull request (see "Comment"): its "Error:" lines, else its end
          failed=
          report() {
            failed="$failed $1"
            { echo "**\`$1\`**"; echo '```'
              { sed -n '/^Error:/,$p' /tmp/kplan-out | grep . || tail -n 20 /tmp/kplan-out; } | head -n 60
              echo '```'; } >> /tmp/kplan-failed.md
          }
          for d in $dirs; do
            apps=$(find "$d" -name main.k -exec dirname {} \; | grep -vx '\.' || true)
            [ -n "$apps" ] || continue
            kplan resolve "$d" > /tmp/kplan-out 2>&1 || { cat /tmp/kplan-out; report "$d"; continue; }
            cat /tmp/kplan-out
            for a in $apps; do
              kplan render . "$a" > /dev/null 2> /tmp/kplan-out || report "$a"
              cat /tmp/kplan-out
            done
          done
          [ -z "$failed" ] || { echo "failed:$failed"; exit 1; }
      - name: Describe the package changes
        if: ${{ !cancelled() }}
        env:
          BASE: ${{ github.base_ref }}
        run: |
          # Only with new lock files or a failure: the run the "Lock files" commit starts stays quiet.
          [ -f /tmp/kplan-dirs ] || exit 0
          [ -s /tmp/kplan-failed.md ] || [ -n "$(git status --porcelain -- '*kplan.lock.yaml')" ] || exit 0
          git fetch -q origin "$BASE"
          # the package of an application, <url>:<version>, from the line Renovate updates
          ref() { sed -n 's/^[[:space:]]*package:[[:space:]]*{[[:space:]]*type:[[:space:]]*oci,[[:space:]]*url:[[:space:]]*\([^,[:space:]]*\),[[:space:]]*version:[[:space:]]*\([^,}[:space:]]*\).*/\1:\2/p' | head -n 1; }
          # the description without the package's identity (version, digest), which always changes
          strip() { awk '/^[^ ]/ { skip = /^package:/ } !skip'; }
          # the release notes of the images the package deploys (metadata.images), a line each
          notes() { awk '/^[^ ]/ { s = $1 } s == "images:" && /^    [^ ]/ { n = $1; sub(/:$/, "", n) } s == "images:" && /^        image:/ { i = $2 } /^ +releaseNotes:/ { u = $2; gsub(/["\047]/, "", u); print "- " (s == "images:" ? n " `" i "`: " : "") "<" u ">" }' "$1"; }
          # a section of the description (metadata, persistence, ...), without its key
          section() { awk -v k="$1:" '/^[^ ]/ { on = ($1 == k); next } on { sub(/^    /, ""); print }' "$2"; }
          # the sections that changed, with their new content; a removed one as "removed"
          changes() {
            for s in "metadata|Metadata|yaml" "persistence|Storage requirements|yaml" \
                     "customResourceHandlers|Custom resource handlers|yaml" "configuration|Configuration schemas|kcl"; do
              k=${s%%|*}; t=${s#*|}; lang=${t#*|}; t=${t%|*}
              section "$k" /tmp/kplan-old > /tmp/kplan-o; section "$k" /tmp/kplan-new > /tmp/kplan-n
              cmp -s /tmp/kplan-o /tmp/kplan-n && continue
              if [ -s /tmp/kplan-n ]; then
                echo "$t:"; echo; echo '```'"$lang"; head -n 100 /tmp/kplan-n; echo '```'; echo
              else
                echo "$t: removed"; echo
              fi
            done
          }
          # the applications whose package version changes, by old and new version: each pair described once
          : > /tmp/kplan-pairs
          for d in $(cat /tmp/kplan-dirs); do
            for a in $(find "$d" -name main.k -exec dirname {} \; | grep -vx '\.' || true); do
              old=$(git show "FETCH_HEAD:${a#./}/kplan.yaml" 2> /dev/null | ref || true)
              new=$(ref < "$a/kplan.yaml")
              [ -z "$old" ] || [ -z "$new" ] || [ "$old" = "$new" ] || echo "$old $new ${a#./}" >> /tmp/kplan-pairs
            done
          done
          LC_ALL=C sort -o /tmp/kplan-pairs /tmp/kplan-pairs
          for pair in $(cut -d' ' -f1,2 /tmp/kplan-pairs | uniq | tr ' ' '|'); do
            old=${pair%|*}; new=${pair#*|}
            apps=$(awk -v o="$old" -v n="$new" '$1 == o && $2 == n { print $3 }' /tmp/kplan-pairs)
            a=$(echo "$apps" | head -n 1)
            if ! (cd "$a" && kplan describe -o yaml "$old" > /tmp/kplan-old && kplan describe -o yaml "$new" > /tmp/kplan-new); then
              echo "$a: kplan describe failed"; continue
            fi
            strip < /tmp/kplan-old > /tmp/kplan-old.k; strip < /tmp/kplan-new > /tmp/kplan-new.k
            cmp -s /tmp/kplan-old.k /tmp/kplan-new.k && continue
            { echo "\`$old\` → \`$new\`, for $(echo $apps | sed 's/[^ ]*/`&`/g; s/ /, /g'):"; echo
              rn=$(notes /tmp/kplan-new); [ -z "$rn" ] || { echo "**Release notes:**"; echo; echo "$rn"; echo; }
              ch=$(changes); [ -z "$ch" ] || { echo "**Package description:**"; echo; echo "$ch"; echo; }; } >> /tmp/kplan-changes.md
          done
          [ ! -s /tmp/kplan-changes.md ] || cat /tmp/kplan-changes.md
      - name: Commit the lock files
        run: |
          git add -- '*kplan.lock.yaml'
          if ! git diff --cached --quiet; then
            git config user.name "github-actions[bot]"
            git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
            git commit -m "Lock files"
            git push
          fi
      - name: Comment on the pull request
        if: ${{ !cancelled() }}
        env:
          GH_TOKEN: ${{ github.token }}
          NUMBER: ${{ github.event.pull_request.number }}
        run: |
          [ -s /tmp/kplan-failed.md ] || [ -s /tmp/kplan-changes.md ] || exit 0
          {
            if [ -s /tmp/kplan-failed.md ]; then
              echo "### Not rendered"
              echo
              echo "These applications don't render with the new versions: their settings may need changes for the new package version (see the changes below), or a registry refused access (see the job's log)."
              echo
              cat /tmp/kplan-failed.md
              echo
            fi
            if [ -s /tmp/kplan-changes.md ]; then
              echo "### What changed for the instances"
              echo
              cat /tmp/kplan-changes.md
            fi
          } > /tmp/kplan-comment.md
          gh pr comment "$NUMBER" --body-file /tmp/kplan-comment.md
```

### On Gitea

`.gitea/workflows/lock.yml`. The job runs in the Argo CD plugin's image (kcl, kplan, git,
curl), in a directory of its own in `/tmp`, reads private registries with the repository's
credentials, and takes the schema from `KPLAN_SCHEMA_OCI` if set:

```yaml
name: lock
on: pull_request   # every pull request: a required check must report on each (see below)
jobs:
  resolve:
    if: gitea.event.pull_request.head.repo.full_name == gitea.repository
    runs-on: ubuntu-latest
    container:
      image: ${{ vars.KPLAN_CMP_IMAGE || 'ghcr.io/kplan-k8s/cmp:0.12.2' }}
    env:
      DOCKER_CONFIG: /tmp/docker
      KPLAN_SCHEMA_OCI: ${{ vars.KPLAN_SCHEMA_OCI }}
      KPLAN_KCL_OCI: ${{ vars.KPLAN_KCL_OCI }}
    defaults:
      run:
        working-directory: /tmp/repo
    steps:
      - name: Checkout the pull request's branch
        working-directory: /tmp
        env:
          TOKEN: ${{ secrets.LOCK_TOKEN || gitea.token }}
          URL: ${{ gitea.server_url }}/${{ gitea.repository }}.git
          BRANCH: ${{ gitea.head_ref }}
        run: |
          git init -q repo && cd repo
          git config http.extraHeader "Authorization: basic $(printf 'x-access-token:%s' "$TOKEN" | base64 -w0)"
          git remote add origin "$URL"
          git fetch -q origin "$BRANCH"
          git checkout -q -b "$BRANCH" FETCH_HEAD
      - name: Log in to the registry
        env:
          HOST: ${{ vars.REGISTRY_HOST }}
          USERNAME: ${{ vars.REGISTRY_USER }}
          PASSWORD: ${{ secrets.REGISTRY_PASSWORD }}
        run: |
          [ -n "$PASSWORD" ] || exit 0
          mkdir -p "$DOCKER_CONFIG"
          printf '{"auths":{"%s":{"auth":"%s"}}}\n' "$HOST" "$(printf '%s:%s' "$USERNAME" "$PASSWORD" | base64 -w0)" > "$DOCKER_CONFIG/config.json"
      - name: Resolve and render
        env:
          BASE: ${{ gitea.base_ref }}
        run: |
          [ -n "$BASE" ] || { echo "the event names no base branch"; exit 1; }
          git fetch -q origin "$BASE"
          dirs=$(git diff --name-only --diff-filter=d FETCH_HEAD...HEAD -- '*kplan.yaml' | xargs -r -n1 dirname | LC_ALL=C sort -u |
            awk '{ for (i = 1; i <= n; i++) if (k[i] == "." || index($0, k[i] "/") == 1) next; k[++n] = $0; print }')
          echo "specs changed in: ${dirs:-none}"
          echo "$dirs" > /tmp/kplan-dirs
          # a failure is reported on the pull request (see "Comment"): its "Error:" lines, else its end
          failed=
          report() {
            failed="$failed $1"
            { echo "**\`$1\`**"; echo '```'
              { sed -n '/^Error:/,$p' /tmp/kplan-out | grep . || tail -n 20 /tmp/kplan-out; } | head -n 60
              echo '```'; } >> /tmp/kplan-failed.md
          }
          for d in $dirs; do
            apps=$(find "$d" -name main.k -exec dirname {} \; | grep -vx '\.' || true)
            [ -n "$apps" ] || continue
            kplan resolve "$d" > /tmp/kplan-out 2>&1 || { cat /tmp/kplan-out; report "$d"; continue; }
            cat /tmp/kplan-out
            for a in $apps; do
              kplan render . "$a" > /dev/null 2> /tmp/kplan-out || report "$a"
              cat /tmp/kplan-out
            done
          done
          [ -z "$failed" ] || { echo "failed:$failed"; exit 1; }
      - name: Describe the package changes
        if: ${{ !cancelled() }}
        env:
          BASE: ${{ gitea.base_ref }}
        run: |
          # Only with new lock files or a failure: the run the "Lock files" commit starts stays quiet.
          [ -f /tmp/kplan-dirs ] || exit 0
          [ -s /tmp/kplan-failed.md ] || [ -n "$(git status --porcelain -- '*kplan.lock.yaml')" ] || exit 0
          git fetch -q origin "$BASE"
          # the package of an application, <url>:<version>, from the line Renovate updates
          ref() { sed -n 's/^[[:space:]]*package:[[:space:]]*{[[:space:]]*type:[[:space:]]*oci,[[:space:]]*url:[[:space:]]*\([^,[:space:]]*\),[[:space:]]*version:[[:space:]]*\([^,}[:space:]]*\).*/\1:\2/p' | head -n 1; }
          # the description without the package's identity (version, digest), which always changes
          strip() { awk '/^[^ ]/ { skip = /^package:/ } !skip'; }
          # the release notes of the images the package deploys (metadata.images), a line each
          notes() { awk '/^[^ ]/ { s = $1 } s == "images:" && /^    [^ ]/ { n = $1; sub(/:$/, "", n) } s == "images:" && /^        image:/ { i = $2 } /^ +releaseNotes:/ { u = $2; gsub(/["\047]/, "", u); print "- " (s == "images:" ? n " `" i "`: " : "") "<" u ">" }' "$1"; }
          # a section of the description (metadata, persistence, ...), without its key
          section() { awk -v k="$1:" '/^[^ ]/ { on = ($1 == k); next } on { sub(/^    /, ""); print }' "$2"; }
          # the sections that changed, with their new content; a removed one as "removed"
          changes() {
            for s in "metadata|Metadata|yaml" "persistence|Storage requirements|yaml" \
                     "customResourceHandlers|Custom resource handlers|yaml" "configuration|Configuration schemas|kcl"; do
              k=${s%%|*}; t=${s#*|}; lang=${t#*|}; t=${t%|*}
              section "$k" /tmp/kplan-old > /tmp/kplan-o; section "$k" /tmp/kplan-new > /tmp/kplan-n
              cmp -s /tmp/kplan-o /tmp/kplan-n && continue
              if [ -s /tmp/kplan-n ]; then
                echo "$t:"; echo; echo '```'"$lang"; head -n 100 /tmp/kplan-n; echo '```'; echo
              else
                echo "$t: removed"; echo
              fi
            done
          }
          # the applications whose package version changes, by old and new version: each pair described once
          : > /tmp/kplan-pairs
          for d in $(cat /tmp/kplan-dirs); do
            for a in $(find "$d" -name main.k -exec dirname {} \; | grep -vx '\.' || true); do
              old=$(git show "FETCH_HEAD:${a#./}/kplan.yaml" 2> /dev/null | ref || true)
              new=$(ref < "$a/kplan.yaml")
              [ -z "$old" ] || [ -z "$new" ] || [ "$old" = "$new" ] || echo "$old $new ${a#./}" >> /tmp/kplan-pairs
            done
          done
          LC_ALL=C sort -o /tmp/kplan-pairs /tmp/kplan-pairs
          for pair in $(cut -d' ' -f1,2 /tmp/kplan-pairs | uniq | tr ' ' '|'); do
            old=${pair%|*}; new=${pair#*|}
            apps=$(awk -v o="$old" -v n="$new" '$1 == o && $2 == n { print $3 }' /tmp/kplan-pairs)
            a=$(echo "$apps" | head -n 1)
            if ! (cd "$a" && kplan describe -o yaml "$old" > /tmp/kplan-old && kplan describe -o yaml "$new" > /tmp/kplan-new); then
              echo "$a: kplan describe failed"; continue
            fi
            strip < /tmp/kplan-old > /tmp/kplan-old.k; strip < /tmp/kplan-new > /tmp/kplan-new.k
            cmp -s /tmp/kplan-old.k /tmp/kplan-new.k && continue
            { echo "\`$old\` → \`$new\`, for $(echo $apps | sed 's/[^ ]*/`&`/g; s/ /, /g'):"; echo
              rn=$(notes /tmp/kplan-new); [ -z "$rn" ] || { echo "**Release notes:**"; echo; echo "$rn"; echo; }
              ch=$(changes); [ -z "$ch" ] || { echo "**Package description:**"; echo; echo "$ch"; echo; }; } >> /tmp/kplan-changes.md
          done
          [ ! -s /tmp/kplan-changes.md ] || cat /tmp/kplan-changes.md
      - name: Commit the lock files
        env:
          BRANCH: ${{ gitea.head_ref }}
        run: |
          git add -- '*kplan.lock.yaml'
          if ! git diff --cached --quiet; then
            git config user.name "gitea-actions"
            git config user.email "gitea-actions@noreply.localhost"
            git commit -m "Lock files"
            git push origin "HEAD:$BRANCH"
          fi
      - name: Comment on the pull request
        if: ${{ !cancelled() }}
        env:
          TOKEN: ${{ secrets.LOCK_TOKEN || gitea.token }}
          URL: ${{ gitea.server_url }}/api/v1/repos/${{ gitea.repository }}/issues/${{ gitea.event.pull_request.number }}/comments
        run: |
          [ -s /tmp/kplan-failed.md ] || [ -s /tmp/kplan-changes.md ] || exit 0
          {
            if [ -s /tmp/kplan-failed.md ]; then
              echo "### Not rendered"
              echo
              echo "These applications don't render with the new versions: their settings may need changes for the new package version (see the changes below), or a registry refused access (see the job's log)."
              echo
              cat /tmp/kplan-failed.md
              echo
            fi
            if [ -s /tmp/kplan-changes.md ]; then
              echo "### What changed for the instances"
              echo
              cat /tmp/kplan-changes.md
            fi
          } > /tmp/kplan-comment.md
          sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' -e 's/\r$//' /tmp/kplan-comment.md |
            awk 'BEGIN { printf "{\"body\":\"" } { printf "%s\\n", $0 } END { print "\"}" }' |
            curl -fsS -o /dev/null -X POST -H "Authorization: token $TOKEN" -H "Content-Type: application/json" --data-binary @- "$URL"
```

Setup:

1. Enable Actions for the repository; a runner with the label `ubuntu-latest` and job
   containers serves it.
2. Commit the workflow to the default branch. Pull requests opened before need a rebase
   (Renovate: the checkbox in its description).
3. Set the variables and secrets (Settings → Actions), e.g. for Harbor:

   | Setting | Value |
   |---------|-------|
   | variable `REGISTRY_HOST` | the registry's host name, e.g. `harbor.example.com` |
   | variable `REGISTRY_USER`, secret `REGISTRY_PASSWORD` | an account with pull access, e.g. a Harbor robot account |
   | variable `KPLAN_SCHEMA_OCI` | the schema's mirror, `<harbor>/<project>/schema`, if the platform names the schema by version only; `KPLAN_KCL_OCI` likewise for the KCL modules |
   | variable `KPLAN_CMP_IMAGE` | optional: the cmp image, e.g. a mirror in your registry |
   | secret `LOCK_TOKEN` | a token of a user with write access, scopes "repository" and "issue" (Read and Write); see below |

Merge only once the workflow has pushed its "Lock files" commit; a merge at the same moment
fails ("the head was updated").

## Protect the main branch

Make the workflow's check required, so that a failing one blocks the merge:

- **Gitea**: Settings → Branches → a protection rule for the default branch → *Enable Status
  Check*, pattern `lock / resolve (pull_request)`.
- **GitHub**: Settings → Rules → a ruleset for the default branch (or Branches → a branch
  protection rule) → *Require status checks to pass*, check `resolve`.

For that:

- The workflow runs on every pull request (no `paths` filter): a required check must report on
  each.
- Set `LOCK_TOKEN`: commits pushed with the workflow's own token start no workflow, so the "Lock
  files" commit would get no check and the pull request could not be merged.

With the required check, Renovate's automerge waits for the "Lock files" commit and its run.
