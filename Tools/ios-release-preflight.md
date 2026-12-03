# Kimis iOS release preflight (read-only)

Run locally with Python 3.9+ and the Airbuild `asc` CLI (verified with
`6.5.0+airbuild.9`). Use an already-connected Apple team; no key files or other
external credentials are needed. Check the team alias with `ASC_READ_ONLY=1 asc auth list`.
Before running, obtain the operator-approved full lowercase Git SHA, marketing
version (not the build number), and Xcode Cloud CI run UUID. Never substitute
`latest`, a branch name, or a build number.

```sh
ASC_AUTH='<approved team alias>' ASC_READ_ONLY=1 python3 Tools/ios-release-preflight.py \
  --expected-commit '<approved 40-character SHA>' \
  --expected-version '<approved marketing version>' \
  --run-id '<approved lowercase Cloud run UUID>'
```

The tool forces `ASC_READ_ONLY=1` for every `asc` invocation and passes the team
through `ASC_AUTH`. It reads the successful completed run and exact source SHA,
then its paginated upload IDs. Build info resolves each ID's linked pre-release
platform and marketing version; exactly one upload must match iOS and the
approved version. The build must be `VALID`, not expired, and have a future
expiration date (keep the operator machine's clock accurate). Its **resource ID**
must also appear in the paginated builds list scoped to Kimis (`1667275125`), iOS
and that marketing version. An identical build number is not sufficient.

The exact iOS App Store version must be unique, `PREPARE_FOR_SUBMISSION` (`appVersionState`
or legacy `appStoreState`; both must agree if returned), and `AFTER_APPROVAL`.
The build relationship must explicitly return `data: null` or the same build ID.
A missing relationship response, an API or CLI error, an ambiguous result, or a
different attachment blocks the preflight. On exit `0`, stdout is one JSON
object with the approved identifiers and the observed build, version, and
attachment IDs (`attached_build_id: null` means no attachment). Exit `1` means
blocked; exit `2` means invalid or missing inputs. Investigate a block rather than
relaxing the filters or trying a newer build.

This is a point-in-time check, not authorization to publish. It never attaches a
build, creates or changes a version, submits, or releases anything. Recheck the
version, build attachment, and review items in App Store Connect before any manual
action. For the separate read-only GitHub dispatch, see the
[workflow runbook](README.ios-app-review.zh-CN.md).

## Verification

Use the Linux Builder from this worktree to run the offline fixtures. They use a
temporary `asc` stub and need no ASC credentials:

```sh
runlinux a4d0ebd1-5a6d-48d4-a9fa-116c2fab8504 --source Tools \
  --command 'python3 -B -m unittest -v test_ios_release_preflight.py'
```

The positive case is fixture-only. Historical run
`3114ea98-1165-46ef-ab75-e6bb01ff5b7e` at commit
`50b8673aa1ce0bce1d8f497eb9b623ec122ee055` uploaded iOS build 210 for
`2.0.2`, which is already released. If manually repeating the historical negative
check, pass expected version `2.0.3`: the preflight must exit `1` and report the
observed iOS marketing version `2.0.2`, not pick any other build.
