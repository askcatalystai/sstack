# sidstack

Sid's agent stack: pstack's rigor with tstack's ship loop, set up for my models and my repos.

- **From pstack** ([cursor/plugins/pstack](https://github.com/cursor/plugins/tree/main/pstack), MIT, by Lauren Tan): the playbooks, the principles, and the tools (`how`, `why`, `architect`, `interrogate`, `arena`, `swarm`, `unslop`, `blast-radius`, `tdd`, `show-me-your-work`…). They stay installed from upstream and run here through `docs/adapter.md`, so upstream fixes keep flowing.
- **From tstack** ([t3dotgg/tstack](https://github.com/t3dotgg/tstack), MIT): `full-send`, `full-stop`, `council`, `file-pr`, `babysit-pr`, `takeover`, `modernize`, `leaving-pr-comments`, forked and tailored here. `sol-loop` became `review-loop`.
- **New**: `sid-mode` (the entry point), `models.md` (one file for every role), `rules.md` (the operator's standing orders, linked into every harness), the board sync (`sid-board.py`), `setup-sidstack`, `install.sh`.

## The idea

sstack on T3 Code:

- **Claude Opus builds and judges UI and UX:** an Opus builder writes it to the `ui-lead` rules, Terra posts before and after screenshots on the card, and the orchestrator decides before any other review. Sol writes the logic.
- **pstack is how we write:** code, tests, reviews and bug work follow its playbooks and principles as closely as this setup allows.
- **Council is how we plan:** several models plan the work once, at the start, onto Kanzo cards, which are the source of truth.
- **tstack's full send is how we ship:** fast and autonomous, from brief to merged PR. The builder records covering tests and typechecks for the head commit in `## Proof`. After the bug pass, head approval, and the orchestrator’s final check, squash-merge the PR and delete its branch.
- **Nobody has to remember:** `rules.md` reaches every model, `sid-mode.sh` holds the current arrangement, and the board moves itself.

## Use

- `sid mode <task>`: matches a playbook, runs it with my roles and review workflow.
- `full send` / `full stop`: one change to a merged / ready PR.
- `council` / `council plan`: seven seats for big plans, three for smaller ones; the plan goes on Kanzo cards, worked to merged PRs through T3.
- `review loop` (Astra) / `sol loop` (Sol).
- `/setup-sidstack`: change a model, smoke-test it, relink.

## The board

Kanzo at http://localhost:4242 is the source of truth, built from `kanzo/` in this repo (upstream v0.2.1 plus our changes, such as workspaces with a dropdown for each product). `install.sh` builds and installs it when `kanzo/` changes. Doing is coding, An open PR moves the card to Review. A merged PR moves it to Deployment while it waits to go live, then to Done. Repos without a deployment step go straight to Done after merge. `scripts/sid-board.py` moves the cards every 20 seconds from facts: running subagents whose titles name a card, GitHub PR state and deployment status. It tags idle cards and restarts a thread that stopped with unfinished work (`touch ~/.config/sidstack/watchdog.off` turns that off). `sid-board.py status` prints where everything stands. `scripts/sid-card.py` posts screenshots and reads the user's comments.

## Roles

See `models.md` (the only place models and efforts are set). Claude Opus orchestrates, triages every review finding and takes the final call; GPT-6.1 Sol writes the logic and an Opus builder writes visible UI; Composer runs a bug pass, then Astra reviews, and Astra's approval is the merge verdict; every model runs as a subagent; risky PRs get one more model from another family; the council is Claude, Sol, Astra, Terra, Composer, Muse and DeepSeek, and the orchestrator synthesises.

## Install

```bash
git clone <this repo> ~/.local/share/sidstack
git clone --filter=blob:none --sparse https://github.com/cursor/plugins ~/.local/share/pstack-src && git -C ~/.local/share/pstack-src sparse-checkout set pstack
~/.local/share/sidstack/install.sh
```

Update: `git -C ~/.local/share/sidstack pull && git -C ~/.local/share/pstack-src pull && ~/.local/share/sidstack/install.sh`.

Needs `gh`, `python3`, the Codex CLI, and for council/OpenCode seats the `opencode` CLI. Works best in T3 Code (`delegate_task`); falls back to Claude Code and Codex.

## Checks and upstream

Run `scripts/check.sh` for syntax checks, skill validation, and tests. See `UPSTREAM.md` for copied skill origins
and `scripts/upstream-check.sh` for upstream change reports.

## How sstack itself ships

Open a PR from a worktree. Run `scripts/check.sh` and put its output and the head commit in `## Proof`. After the bug pass, the reviewer approves the head and the orchestrator makes the final call. Merge with `gh pr merge <pr> --squash --delete-branch --match-head-commit <approved-sha>`. Then update the installed checkout with `git -C ~/.local/share/sidstack pull --ff-only`.

`install.sh` installs a hook that refuses a direct push to main unless the change is limited to `models.md`, `rules.md`, or both.

## Licenses

pstack and tstack are MIT; their licenses are in `LICENSE.pstack` and `LICENSE.tstack`.
