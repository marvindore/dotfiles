# SilverBullet

Generic config is in the public repo `https://github.com/marvindore/silverbullet-config`. Private data is not in that repo. This page tells you how each host gets the config, and where the private data goes.

This setup needs SilverBullet **3.0 or later**. The repo pins the image (`SB_VERSION`), so an upgrade is a decision, not a side effect of `docker compose pull`.

## Reference: private data

| Item | Home server | Work Mac |
|---|---|---|
| Admin account | Created once in the setup page on the first start. It lives in `DATA_PATH/users.json`. | None. The init container seeds `users.json` as `{}`, so there is no login. The port is local only. |
| `DATA_PATH` (server data root: `spaces.json`, `users.json`) | Portainer stack variable. Required. | Written by chezmoi. Value: `~/docker/silverbullet/data`. |
| `SPACE_PATH` (the notes) | Portainer stack variable | Written by chezmoi from `silverbulletSpacePath` |
| `STUDY_PATH` | Portainer stack variable. Required. Full path of the study clone, for example `/home/<user>/study`. | Written by chezmoi. Value: `$HOME/study`. |
| `BIND` | Portainer stack variable | Written by chezmoi. Value: `127.0.0.1:3010`. |
| `CA_BUNDLE` | Not used | Written by chezmoi. Value: `~/docker/silverbullet/ca-certificates.pem`. |
| `CONFIG_REPO_URL` | Do not set. The default is the public repo. | Do not set. |
| `SB_VERSION` | Leave the default. It pins the image. | Leave the default. |
| `Home.md`, private tag colors, private plugs in `Library/Config.md` | The space | The space |

## Explanation: how the work Mac gets the config

The work Mac has no manual steps. The script `.chezmoiscripts/run_after_start-silverbullet.sh.tmpl` runs on every `chezmoi apply`. It always syncs the repo and writes `.env`. It deploys only when something changed. It does these steps:

0. It uses the Docker that already runs, for example Docker Desktop. It starts colima only when no Docker daemon answers. Colima does not need to be installed if Docker already runs.
1. It clones the public repo to `~/docker/silverbullet-config`, or, if the clone exists, fetches and resets it to the remote. This is a deploy-only clone, so local edits there are lost. A failed update only gives a warning.
2. It exports the macOS certificates to `~/docker/silverbullet/ca-certificates.pem`, if the file does not exist.
3. It writes `deploy/.env` from the chezmoi data (`SPACE_PATH`, `DATA_PATH`, `STUDY_PATH`, `CA_BUNDLE`, `BIND`). The values are not secret, so no `.env` is committed or typed by hand.
4. It decides if a deploy is needed. It deploys when one of these is true: the commit SHA of the repo changed (a force push counts), the `.env` content changed, the container is not running, the last image pull is 7 or more days old, or you set `SB_FORCE=1`. If none is true, it prints "up to date" and stops.
5. When it deploys, it pulls the images, runs the init container, and runs `docker compose up -d` with the work override, in the project `silverbullet`. The work override mounts the checkout from step 1 into the init container, so init uses that exact commit and does not clone the repo again. The init container does these things:
   - It seeds `DATA_PATH/spaces.json` (one space named `SilverBullet`, folder `/notes`) and `users.json` (`{}`), only when they are missing.
   - It replaces `Library/Local` in the space with the repo's copy.
   - It copies the pinned third-party libraries (Silverware, Excalidraw) into `Library/`. The commits are listed in `deploy/vendor-libraries.sh`.
6. After a successful deploy, it saves the SHA, the `.env` hash, and the pull time in `~/docker/silverbullet/.deploy-state`. A failed deploy saves nothing, so the next apply tries again.

To force a deploy, run `SB_FORCE=1 chezmoi apply`. To see the decision without a deploy, run the rendered script with `SB_DRY_RUN=1`.

The first run on SilverBullet 3 also changes your notes folder. SilverBullet moves `CONFIG.md` to `Library/Config.md` the first time it starts. The init container deletes the retired `Library/Local/Theme.md`, because it replaces the whole `Library/Local` folder.

The first run also removes the legacy stack. The legacy stack is the `docker-compose.yml` and `init-config.sh` that older versions of the script wrote to `~/docker/silverbullet`. The script stops that stack, then deletes those two files.

The PWA takes its name from the space name. The seeded space is named `SilverBullet` on purpose: Hammerspoon (`alt+n`) and AeroSpace (workspace N) match that name, and a space named `Notes` would collide with the macOS Notes app on `alt+q`.

Do not put variables in `.bashrc` or `.zshrc`. Docker Compose reads `.env`, not your shell rc files. A shell variable also overrides `.env` without a warning.

## How-to: set up a new work Mac

1. Run `chezmoi init`. Select the profile `work`. Enter the space path when asked.
2. Run `chezmoi apply`.
3. Open `http://127.0.0.1:3010`.
4. Run `System: Reload` in SilverBullet.

## How-to: update the work Mac after you change the public repo

1. Push the change to the public repo.
2. Run `chezmoi apply`. The script sees the new commit, pulls the images, and copies the pages again.
3. Run `System: Reload` in SilverBullet. Space Lua and style changes need a reload.

## How-to: set up the home server

1. In Portainer, click Stacks, then Add stack. Set the build method to Repository.
2. Enter `https://github.com/marvindore/silverbullet-config.git`. Set the compose path to `deploy/docker-compose.yml`.
3. Under Environment variables, add:
   - `DATA_PATH`: the server path of the data root, for example `/srv/silverbullet/data`
   - `SPACE_PATH`: the server path of your notes, for example `/srv/silverbullet/space`
   - `STUDY_PATH`: the full path of the study clone (see the next how-to)
   - `BIND`: `0.0.0.0:3000`, or the address your reverse proxy uses
4. Deploy the stack.
5. Open the server. The setup page asks for an admin username and password. Create the account.
6. Create the first space: name `SilverBullet`, folder `/notes`, path `/`. The folder already has the managed pages, so the wizard adds no starter content.
7. Sign in. The Studio theme follows your system light or dark setting.

Do not set `SB_LOCAL_MODE` at home. It seeds a no-login server and skips the setup page.

To update the server after you change the public repo, redeploy the stack in Portainer. You can also turn on the GitOps update setting. Check once that a redeploy runs the init container again. If it does not, redeploy with the Re-pull image and redeploy option.

Keep a copy of the four variable values and the admin password in your password manager. A rebuilt server needs them again.

## How-to: set up the public study notes on the home server

The public repo `https://github.com/marvindore/study` is mounted over the `Study/` folder in the space. The clone is on local disk, not on the NAS.

1. On the Docker host, run `git clone https://github.com/marvindore/study.git ~/study`. Use a deploy key or token if you want to push.
2. In Portainer, add the stack variable `STUDY_PATH` with the full path, for example `/home/<user>/study`.
3. Redeploy the stack. The stack does not start if `STUDY_PATH` is not set.
4. Add a cron job on the host. It pulls, commits, and pushes. Example: `*/10 * * * * cd ~/study && git add -A && (git diff --cached --quiet || git commit -qm sync) && git pull -q --rebase && git push -q`.

On the work Mac, `chezmoi apply` clones the repo to `~/study`. Run `studysync` to commit, pull, and push.

## Explanation: the theme, features and libraries

The `Studio` theme is a light and dark pair. It follows your system setting when the page loads and whenever the system switches. `Theme: Toggle Light/Dark` overrides it until the next reload. Both themes set only colors and font suggestions. The shared shape (headings, callouts, spacing) is on `Library/Local/Themes/Studio` and is scoped to the two Studio themes, so picking a stock theme leaves nothing behind.

The init container also installs these third-party libraries, at commits pinned in `deploy/vendor-libraries.sh` of the public repo:

- **Silverware** (`damesene/silverware-libraries`): databases of pages with table, list, board, calendar and timeline views, editable tables, columns, file cards and a selection toolbar. It turns off SilverBullet's built-in selection bubble (`Features` page). The ⋮ line handle and `Alt-Up` and `Alt-Down` stay on.
- **Excalidraw** (`LogeshG5/silverbullet-excalidraw`): `/excalidraw` in a page.

SilverBullet 3 has the graph (`Cmd-Shift-g`), linked mentions, full-text search (`Cmd-Shift-f`) and callouts built in. No plug is needed.

## How-to: update a third-party library

1. In the public repo, open `deploy/vendor-libraries.sh`.
2. Change the SHA of the library. Read the library's changelog first: both are small community projects.
3. Push. Run `sbu` on the work Mac, and redeploy the stack at home.
4. Reload SilverBullet twice.

## How-to: upgrade SilverBullet

1. Read the release notes of the new version, especially the entries marked breaking.
2. In the public repo, change the default of `SB_VERSION` in `deploy/docker-compose.yml`.
3. Check that the pinned Silverware commit still supports it. The Silverware repo states the SilverBullet version its tests run against.

## Reference: public and private paths in the space

| Path in the space | Source | Visibility |
|---|---|---|
| `Library/Local/` | `silverbullet-config`, copied by the init container | Public |
| `Library/damesene/`, `Library/LogeshG5/` | Third-party libraries, copied by the init container at pinned commits | Public |
| `Library/Private/`, `Library/Config.md` | The space only | Private |
| `Study/` | `study`, mounted from `STUDY_PATH` | Public |
| All other paths | The space only | Private |

Do not link from a page in `Study/` to a private page. The link text shows the private page name. Do not put work names, ticket numbers, or internal URLs in `Study/`.

## How-to: add private pages

Put private pages in the space, outside `Library/Local`. The init container overwrites `Library/Local` each time it runs.

SilverBullet 3 runs `space-lua` and `space-style` blocks only from pages under `Library/`. A block on any other page is shown, but it does not run. Private styles and scripts therefore go under `Library/Private/`, which the init container never touches. Ordinary notes can stay anywhere.

1. Create `Home.md`. Link to `[[Library/Local/Dashboard]]`. Add your private queries, project names, and internal URLs.
2. Add private tag colors to a page such as `Library/Private/Tags.md`. Use a `space-style` block:

   ```space-style
   .sb-hashtag[data-tag-name="project"] {
     background: #7c3aed;
     color: white;
   }
   ```
3. Keep `Library/Config.md` in the space. Add private configuration there. The init container never changes `Library/Config.md`. It is the file SilverBullet 2 called `CONFIG.md`.

## Reference: update rules

- The init container copies `Library/Local` from the public repo each time it runs. It overwrites local edits in that folder.
- Do not put secrets or internal names in the public repo.
- To change a generic page, edit the public repo. Then update the host as described above.
