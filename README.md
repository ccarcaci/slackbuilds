# slackbuilds_toolbox

Tooling to build, lint and package my SlackBuilds, targeting the
Slackware 15.0 branch. The SlackBuilds themselves live in a clone of my
fork of the official SlackBuilds.org repository, so every change is a git
diff against what SBo actually ships.

## Packages

- **development/age**: installs the official static `age`
  release tarball: `age`, `age-keygen`, `age-inspect` and the
  `age-plugin-*` helpers. No compiler/Go toolchain needed, x86_64 only.
- **development/sops**: installs the official static `sops`
  binary. No compiler/Go toolchain needed, x86_64 only.

https://slackbuilds.org/repository/15.0/development/age/

https://slackbuilds.org/repository/15.0/development/sops/

`make packages` lists every package in the fork whose `.info` carries
`MAINTAINER_EMAIL`.

## Setup

1. Fork https://github.com/SlackBuildsOrg/slackbuilds on GitHub.
2. Clone the fork next to this repo, where `FORK_OFFICIAL_SLACKBUILDS_PATH`
   (default `../slackbuilds_fork`) points, and track the official repo:

   ```sh
   git clone git@github.com:<you>/slackbuilds_fork.git ../slackbuilds_fork
   git -C ../slackbuilds_fork remote add upstream https://github.com/SlackBuildsOrg/slackbuilds.git
   ```

3. Cloned it somewhere else? Pass the path, relative to the Makefile or
   absolute: `make lint PKG=development/age FORK_OFFICIAL_SLACKBUILDS_PATH=/path/to/clone`.

## Updating a package

Start every change from the current official tree, never from an older
local copy: SBo admins may edit what you submit.

```sh
cd ../slackbuilds_fork
git fetch upstream
git switch --create age-1.4.0 upstream/master
# edit development/age/*, reset BUILD to 1 on a version bump
cd -
make lint PKG=development/age
make try PKG=development/age
git -C ../slackbuilds_fork diff upstream/master   # review exactly what changes
```

Then submit: open a pull request from the branch, or upload
`dist/age.tar.gz` through https://slackbuilds.org/submit/.

## Usage

Requires GNU make and Docker. `PKG` is the package path inside the fork,
`<category>/<name>`. Every target except `help`, `packages` and `clean`
runs inside a Slackware 15.0 container (`linux/amd64`, emulated on arm64
hosts) with this repo mounted on `/mnt` and the fork mounted read-only
on `/fork`. Run `make help` for the full list.

| Target | What it does | Image |
|--------|--------------|-------|
| `packages` | lists the fork packages maintained by `MAINTAINER_EMAIL` | host |
| `download PKG=<cat>/<name>` | fetches the `.info` downloads into `dist/downloads/<name>/` and checks their MD5SUM | `aclemons/slackware:15.0` |
| `package PKG=<cat>/<name>` | builds `dist/<name>.tar.gz` from the fork for submission, downloads excluded | `aclemons/slackware:15.0` |
| `try PKG=<cat>/<name> [RUN="<cmd>"]` | builds, installs and runs the package (default `RUN`: `<name> --version`) in a throwaway container | `aclemons/slackware:15.0` |
| `build PKG=<cat>/<name>` | runs the SlackBuild, writing the package to `dist/` | `aclemons/sbo-maintainer-tools` |
| `lint PKG=<cat>/<name>` | `sbolint` on `dist/<name>.tar.gz`, `sbopkglint` on the built package | `aclemons/sbo-maintainer-tools` |
| `package_all`, `lint_all` | `package` / `lint` for every package `packages` lists | |
| `clean` | removes `dist/`, download cache included | host |

Notes:

- The fork is never written to: `build` and `try` run the SlackBuild
  from a fresh copy in `dist/stage/<name>/`, together with the cached
  downloads, so no binaries end up in the fork's working tree.
- `package` and the builds read the fork's working tree, uncommitted
  edits included: commit before submitting so the PR and the tarball match.
- The slackware image has no CA certificates, so `download` mounts the
  host's bundle; set `CA_BUNDLE=<path>` if it isn't found.
- `build` and `lint` use the sbo-maintainer-tools image because the
  slackware one has no `strip`; `try` packages unstripped binaries, so
  it is a smoke test only.
- Containers run as root: on Linux hosts, `dist/` ends up root-owned.

## Submission Guidelines (slackbuilds.org)

Before submitting/updating a build on SBo:

- Run `sbolint` and `sbopkglint` (from `sbo-maintainer-tools`) on the
  script and the built package — catches rejection-causing issues
  before you submit (`make lint PKG=<category>/<name>`).
- Build and test on a full Slackware install of the target branch,
  latest patches applied.
- Check the repo, pending and ready queues for duplicates first.
- Submit as a tar archive via the `/submit/` form containing only
  `$PRGNAM.SlackBuild`, `.info`, `slack-desc`, `README` (+ patches if
  any) — **no source code**.
- For updates to an existing package, contact the current maintainer
  via the `.info` file first; if unresponsive, escalate to the
  mailing list. Unmaintained builds can be adopted.

Source: https://slackbuilds.org/guidelines/ and https://slackbuilds.org/faq/
