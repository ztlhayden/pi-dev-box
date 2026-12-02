# Indy Center projects

The team's engineering docs are at https://tech.flyindycenter.com. Fetch the matching page before setting up or running a repo here, or deciding how to branch, use Jira, or wire up auth, Workers or CI:

- `/start-here/`: how the services fit together
- `/projects/`: every repo, and whether it is still active
- `/development/setup/`: local setup, environment, common commands
- `/patterns/auth/`: auth, Worker shapes, RPC versus Queues, CI workflows
- `/agreements/definition-of-done/`: definition of done, Jira, branching, CI

For the whole site in one fetch (about 100 KB), use `/llms-full.txt`; `/llms.txt` indexes it.

The docs set each project's conventions; this machine's GitHub and safety rules still apply on top. When a page disagrees with the code, tell the user which one looks right.

Use the package manager the repo's lockfile names: `package-lock.json` is npm, `pnpm-lock.yaml` is pnpm. This replaces the machine-wide pnpm rule for repos here. npm on this machine skips install scripts, as pnpm does; when a package fails because its script never ran, ask the user before running `npm rebuild <package>`. The same setting skips a script's `pre` and `post` companions (`pretest`, `prepublishOnly`), so a step a script needs goes in the script itself (`"test": "tz build && vitest run"`).

Start dev servers as tracked background tasks, so the session can stop them by task.

The user's private notes in `~/code/ai-notes` hold facts the docs site lacks or has wrong:

- VPS work (any app deployed there, backups, the server itself): `docker-infrastructure/README.md` and its `research/vps-patterns.md`
- Jira items, before writing or editing one: `agents/jira.md`

## Repos cloned here

From the Indy-Center GitHub organisation. `/projects/` on the docs site is the full list and says which are active.

| Folder | What it is |
| --- | --- |
| `airports-redirect-worker` | Worker redirecting airports.indy.center to the wiki's pilots section |
| `bookings-worker` | Worker wrapping the ATC booking API (in development, not deployed) |
| `brand-guide` | brand.flyindycenter.com: the brand guide's pages and the logo and mark files |
| `community-website` | flyindycenter.com (SvelteKit): roster, events, feedback, partners, admin |
| `design-system` | Indy Centerline, the design system's npm packages |
| `developer-portal` | tech.flyindycenter.com, the team's engineering docs (Astro Starlight) |
| `docker-infrastructure` | Traefik and the backup runner for each VPS server |
| `email-worker` | Worker sending ARTCC-wide email broadcasts to the roster |
| `identity` | Sign-in Worker for `*.flyindycenter.com` (VATSIM Connect, sessions, RPC) |
| `indy-larry` | Discord bot showing which ZID facilities are staffed on vNAS |
| `indy-library` | Document library for pilots and controllers (SvelteKit on Workers) |
| `moodle` | Moodle, Indy Center's learning management system, on ALEXANDRIA |
| `payload` | Payload CMS at cms.flyindycenter.com, on ALEXANDRIA |
| `postiz` | Social media scheduler for the events team |
| `scheddy` | Session scheduling; a fork of ZTL's scheddy |
| `status` | Worker at status.flyindycenter.com that checks sites and backups |
| `teamspeak-server` | TeamSpeak 3 voice server, on ALEXANDRIA |
| `training-tools` | training.flyindycenter.com: controller training management (SvelteKit) |
| `wiki` | The Indy Center Wiki (Wiki.js) at wiki.flyindycenter.com, on ALEXANDRIA |
