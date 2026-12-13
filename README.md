# TermAI

A coding agent for iPhone, in the spirit of Claude Code. Point it at any gateway that speaks the OpenAI-compatible or the Anthropic Messages API (base URL, API key, model IDs). On your servers it runs commands over SSH and reads, edits and searches the files of a project folder. Without a server it works in an on-device workspace. It can also fetch URLs.

The app is one chat screen with a menu on the left (a sidebar on iPad). From the menu: **Chats**, **Files** (browse and **edit** the project's files), **Changes** (the agent's diffs, undo, commit and push), **Terminal** (a real shell on the server: vim, htop, tmux), **Preview** (a web app running on the server, in an in-app browser), **Connectors** and **Settings**. The look is warm paper in light mode and warm charcoal in dark, with a clay accent; built with the iOS 26 SDK, the bars and the composer use Liquid Glass (a frosted material on iOS 17 to 25).

The idea: what you would do on a computer next to the agent, reading the code, fixing a line by hand, running `git rebase -i` or `htop`, opening the site you just deployed, works from the phone too.

## Install

Every push builds an unsigned IPA on GitHub Actions.

1. Download the IPA from the [**latest** release](../../releases/tag/latest), which every successful build on `main` replaces. `TermAI-<version>-<build>.ipa` has a new name for every build, so an older download cannot be mixed up with it; `TermAI-unsigned.ipa` is the same file under a link that never changes. The IPA is also attached to each **Build** run under *Actions*. Preview branches have rolling prereleases under `preview-<branch>` (with `/` replaced by `-`).
2. Sign and install it with your sideloading tool (AltStore, Sideloadly, TrollStore, or your own certificate).
3. Check what is installed: the bottom of Settings shows `TermAI <version> (<build>)`, and the build is the run number in the release title. Until a gateway exists, the new chat shows the commit too.

The release also has `build-info.txt` (version, Xcode and SDK, and strings checked in the app binary), `mcp-live.txt` (the app's MCP client against a real server), and simulator screenshots of each theme, a new chat, an unfolded turn, the chats list, an approval, the settings, the terminal and the connectors. When a build fails, the workflow opens an issue with the compiler errors.

## Use

First launch: tap **Add a gateway** (or open Settings using the gear in Chats) and fill in the base URL and API key. `/setup` does the same step by step in the input line.

### The menu

☰ (or a swipe from the left edge) opens the menu; on iPad it is a sidebar. From the top:

| Where | What |
| --- | --- |
| search | filters the chats by title as you type |
| *Working on* card | where the agent works (This iPhone or an SSH server), the folder and the model; tap it to switch server or folder |
| **New chat** | a new chat; the one you were in stays in the list |
| tiles | **Files**, **Terminal**, **Preview** and **Changes**, each with what it holds (folder, *Running*, port, number of files); Terminal and Preview need a server |
| Connectors | MCP servers the agent can use |
| Chats | Today, Yesterday, This week and Earlier; long press to delete (with Undo), *All* for every chat |
| ☀︎ / ☾ | light or dark |
| Settings | gateways, SSH environments, appearance, text size; the version on the right |

In the chat: **+** adds photos or files, the mode chip says how the agent works (ask, plan, bypass), the model chip picks the model and effort, and the title's menu shares the chat, starts a new topic, deletes the chat and switches the server and folder.

### Editing a sent message

Long press your message: **Edit** takes the chat back to just before it (what came after leaves the chat and the model's context) and puts the words back in the composer. If the agent changed files since, **Edit and undo N file changes** puts those back too, and stops without touching the chat if a file was changed somewhere else. **Undo** over the composer brings the chat back until you send. **Send again** sends the same words at the end; **Copy** copies them. ⌘E edits the last message. Stopping a run before any answer also gives the message back. Messages before a new topic or a compaction cannot be edited: the model no longer has them.

Photos go to the model as images (it needs to be a vision model). PDFs go in as their text and text files up to 400 KB are put into the prompt; other files are copied into the workspace's `Inbox/` folder. Files come through the system document picker as copies, so iCloud Drive and other file providers work. Each file shows as *Reading…* until it is ready, then with its type and size; a line over the input says it was attached, saved to `Inbox/`, or what went wrong.

### Files and Changes

**Files** (in the menu) lists folders first with faint icons, monospaced names, hairline separators and no size labels. The subtitle shows the Git branch and host:path; use the leading parent button to go up and pull to refresh. The magnifier toggles a local name filter for the current listing. Modified files have a warning dot; untracked files have an accent dot. Tap a file for a full-screen numbered UTF-8 viewer (up to 200 KB), with **Edit** (the pencil, see *Editing files*) and **Ask about this file** to attach its content to your next chat prompt. With no SSH project selected, **Open folder…** uses the existing folder picker.

Agent `write_file` and `edit_file` changes are recorded per chat and turn. Open **Changes** from the changes pill above the composer or the Files capsule for per-file unified diffs and added/deleted line counts. **Undo last turn** and **Undo all** require confirmation, restore originals, delete newly created files, and tell the model what was reverted. External edits stop undo rather than being overwritten; binary, unreadable and over-512-KB files remain listed without snapshots or undo. Shell, terminal and MCP mutations cannot be tracked by these file-tool snapshots. Sidecars under `changes/<session>.json` leave old session JSON unchanged.

On an SSH Git project, **Commit & push** stages the tracked paths, commits with your message, then pushes, only after confirmation. It refuses an already-staged index to avoid accidentally committing other files. Other edits to the same tracked paths are included. Output and errors remain visible; a failed push may still have made a local commit, and undo history is retained. Review the state in Terminal before retrying. These controls are hidden on This iPhone and outside Git repos.

For offline CI previews, launch with `-demo -demoFiles` or `-demo -demoChanges`; both use fake data and never connect to a host.

The new-chat prompt accents the current folder. SSH projects show their Git branch and uncommitted path count, cached per place for a minute; unavailable Git status stays quiet. The header dot is green for the on-device workspace or a connected host, grey for unknown/offline hosts.

During a run, tools form a collapsible timeline. Tap a row for output; edits include a small diff, and plans show completed progress. **Next** chips above the composer can be removed before delivery. With no text, **Stop** stops the run; while typing, send queues a follow-up.

Approvals show a short question, the full action in a capped scrollable code block, a one-line risk summary, an optional explanation and Allow/Deny. Redirect by typing in the regular composer, not a second approval input. Tags are lexical hints, not a guarantee of safety and not permission rules. **Allow once**, **Deny**, scoped **Always**, and typed `y`/`n`/`a` still work; any other reply redirects the agent. The offline screenshot flags include `-demo -demoHome`, `-demoActivity`, `-demoApproval` and `-demoQueue`.

### Gateways

Each gateway in Settings has:

- **API format**: *OpenAI-compatible* (`/chat/completions`: OpenAI, OpenRouter, LiteLLM, Ollama, most proxies) or *Anthropic Messages* (`/messages`). `api.anthropic.com` picks Anthropic by itself.
- **Base URL** and **API key**, with the auth scheme: `Authorization: Bearer <key>` or an `x-api-key` header (the Anthropic default).
- **Custom headers** sent with every request (routing, tenant, `HTTP-Referer`, …).
- **Stream idle timeout**: how long to wait for the next bytes of an answer (default 300 s).
- **Model discovery**: fills the model picker from the gateway's `/models` at launch. A model list typed in by hand overrides it; its first entry is the default.
- **Default effort**, the **context window** (e.g. `200k`, `1m`; default 128k) and, for the Anthropic format, **max output tokens** (default 32000).

Effort is sent as `reasoning_effort` (`low`, `medium`, `high`, `xhigh` for Extra, `max`); OpenRouter gets its `reasoning` object instead, and the Anthropic format gets `output_config.effort`. Auto sends nothing, which is the safe choice for models that do not reason. *Always start with the default model* (Settings › Agent) resets model and effort for each new session.

In the Anthropic format the app sends `anthropic-version: 2023-06-01` unless a custom header sets another, converts tool calls, tool results and images to Anthropic blocks, and passes thinking blocks back during a tool-use loop as the API requires.

### Commands

| Input | What it does |
| --- | --- |
| plain text | send a prompt to the agent |
| `!uptime` | run a command on the selected SSH host yourself (`!vim`, `!htop` and the like open the terminal) |
| `/terminal` | open the terminal on the SSH host |
| `/preview [port]` | open a web app on the SSH host |
| `/model [id]` | list or switch models |
| `/effort [auto\|low\|medium\|high\|extra\|max]` | reasoning effort |
| `/profile [name]` | list or switch API profiles |
| `/host [name\|off]` | list or switch SSH hosts |
| `/cd [path\|off]` | set the project folder on the SSH host (see below) |
| `/approve [ask\|auto]` | whether tool calls need your OK |
| `/compact` | summarize the session so a long task keeps fitting the model's context |
| `/theme [id]` | `desktop`, `dark`, `crt-green`, `crt-amber`, `light` |
| `/system [text\|reset]` | custom system prompt |
| `/new`, `/sessions [n]`, `/retry` | session control |
| `/copy`, `/export`, `/clear` | copy the last answer, share as Markdown, clear the screen |

### Terminal

**Terminal** in the menu (or `/terminal`, or ⌘T) opens a login shell on the chat's SSH environment, on a real pseudo-terminal, so full-screen programs work: `vim`, `nano`, `htop`, `less`, `tmux attach`, `git add -p`, `ssh` to the next host. It starts in the open project folder.

- The key row over the keyboard has esc, ctrl, tab, the arrows and the symbols a phone keyboard hides; a hardware keyboard works as on a computer.
- The shell keeps running when you close the screen (the chevron at the top left) and is there when you open it again. It has its own SSH connection, so the agent's commands and switching the chat's folder do not touch it. *End session* in the ⋯ menu closes it; *Reconnect* starts a new one.
- `!vim notes.txt`, `!htop`, `!less log.txt` and other commands that need a terminal, typed in the chat, open the terminal and run there.
- ⋯ › *Ask the agent about the screen* puts what the terminal shows into the message box.
- Text size is in the ⋯ menu.

### Preview

**Preview** in the menu (or `/preview 3000`, or ⌘⇧P) opens a web app running on the server in a browser inside TermAI. The port on the server is forwarded over SSH to a port on the iPhone (like `ssh -L`), so a dev server that only listens on the server's `localhost` works, with nothing opened to the internet.

- The port menu lists the ports the server listens on (`ss` or `netstat`), and the usual dev ports (3000, 5173, 8000, 8080, 4200, 5000).
- The address field takes a path (`/api/health`); back, forward and reload are there. Swipe from the edge to go back.
- The page stays as it was when you close the screen and open it again.

### Editing files

In **Files**, open a file and tap the pencil. The editor has line numbers, colours for about twenty languages (by the file name), find and replace (the magnifier, or ⌘F), undo, and a row of keys over the keyboard: tab, brackets, quotes, operators, and a key that hides the keyboard. **Save** (⌘S) writes the file on the server or in the workspace. If the file changed since you opened it (the agent edited it, a deploy, another editor), Save asks before overwriting. Closing with unsaved changes asks too.

### Keyboard and iPad

On iPad the menu is a sidebar next to the chat (the button at the top left hides it), and the chat keeps a readable width. With a hardware keyboard, hold ⌘ to see the shortcuts:

| Keys | What |
| --- | --- |
| ⌘N, ⌘⇧N | new chat, new topic |
| ⌘K | chats |
| ⌘↩, ⌘. | send, stop |
| ⌘Y, ⌘⇧D | allow, deny the waiting action |
| ⌘0 | menu or sidebar |
| ⌘O, ⌘⌥D | Files, Changes |
| ⌘T, ⌘⇧P | Terminal, Preview |
| ⌘, | Settings |

### Connectors (MCP)

*Manage connectors* (in **+** and in Settings) adds remote MCP servers that speak Streamable HTTP. Presets: **DeepWiki** (no key), **Context7** (optional key) and **GitHub** (`https://api.githubcopilot.com/mcp/` with a personal access token). Each connector has a URL, an optional bearer token kept in the Keychain, extra headers and an on/off switch; *Test connection* lists its tools.

The tools of every connector that is on are offered to the agent as `mcp_<connector>_<tool>`. Tools the server marks read-only run without asking; the rest go through the usual approval. Servers that only allow an OAuth sign-in are not supported yet.

### Plans and progress

For a task with several steps the agent looks around first, then writes a plan with `update_plan` (3 to 7 steps) and keeps it current while it works. The plan never needs approval.

Each turn folds what the agent did, its reasoning, tool calls and the notes between them, into one line: *Working… · 4 actions* with the current command while it runs, *Worked · 12 actions* once it is done, and the plan under it. Tap the line to see every step. Your prompt, the final answer and errors always stay in view; turns you start with `/` or `!` are not folded. One message can take up to 100 tool rounds.

### Working on a project

Pick the SSH environment in the place chip (or `/host web1`), then open a folder from the same chip (or `/cd ~/app`). From then on:

- `read_file`, `write_file`, `edit_file`, `list_files`, `glob` and `grep` act on that folder on the host, and `ssh_exec` commands start there. The place chip shows its name.
- `edit_file` replaces an exact snippet, like Claude Code's Edit tool. The approval prompt shows the change as a red/green diff before anything is written.
- `grep` uses ripgrep when the host has it and `grep -E` otherwise. Nothing needs to be installed on the server: the tools use `sh`, `base64`, `find` and `grep`.
- An `AGENTS.md` or `CLAUDE.md` in the folder is added to the system prompt.

`/cd off` goes back to the on-device workspace.

### Long sessions

The ring in the agent chip and the usage line under each answer (`ctx N%`) show the share of the model's context window the last request used. Set the window per gateway in Settings. As a run nears the limit, older tool output in the request is shortened automatically. From 85% on, TermAI suggests `/compact` (also in the agent chip's menu), which asks the model for a handoff summary and continues from it.

Models that stream their reasoning as `reasoning_content` or `reasoning` (DeepSeek and OpenRouter, for example) show it as a dim `✻ thinking` block. Tap it to expand. It is never sent back to the model.

If you switch apps mid-run, iOS gives the run about 30 seconds of background time to finish. In Settings, **Task notifications** opts into local alerts for completion, failures and approval requests while the app is inactive. iOS asks for permission; if denied, the switch stays off. Tapping an alert opens its chat. Approval alerts offer **Deny**, plus **Allow** (once, after device authentication) only for eligible low-risk calls. Quick Allow reuses scoped-Always eligibility and risk tags, and is conservatively limited to simple read-only shell commands, project file edits and localhost fetches; sudo/privileged, destructive, risk-tagged, chained/redirected and unknown/broad commands require in-app review. Actions match both the chat and the pending approval ID: stale alerts never approve another request. A response requests a bounded background grace (up to about 25 seconds), not unrestricted execution. Notifications are local, not remote push; a suspended or terminated run cannot be resumed by a stale alert.

### Settings and saved chats

Everything opens from the menu: Chats, Files, Changes, Terminal, Preview, Connectors and Settings; **Done** closes a sheet. Files shows a plain list with a local name filter and change dots; tapping a file opens a full-screen numbered viewer. The changed-files capsule opens Changes, with edge-to-edge diffs, toolbar Undo and one Commit & push action.

Gateways show a connection dot, model count and model-discovery time. Settings checks lazily with an eight-second timeout and caches successes and failures for five minutes; demo mode stays offline. Environments show **connected** or **offline**, plus the last successful connection time when known. **Always allowed** lists this chat's rules for the current environment; revoke one or **Revoke all** (including inactive environments' rules).

Choose a theme from the Theme picker. **Text size** scales the app from 85% to 130%, on top of your iPhone's Dynamic Type setting. Terminal output and code keep their monospaced face and scale too; existing font-size preferences remain the base size.

The clock opens all saved chats, in 60-result pages. Search checks all saved titles first, then message text, one chat at a time in the background. **Show more** reveals older results. Swipe to delete and tap **Undo** within five seconds to restore a chat. Deletion is finalized after that delay or when the app backgrounds, and removes its Changes history too.

### Endpoints

| Provider | Base URL |
| --- | --- |
| OpenAI | `https://api.openai.com/v1` |
| Anthropic (Anthropic format, chosen automatically) | `https://api.anthropic.com/v1` |
| Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` |
| OpenRouter | `https://openrouter.ai/api/v1` |
| DeepSeek | `https://api.deepseek.com/v1` |
| Mistral | `https://api.mistral.ai/v1` |
| Groq | `https://api.groq.com/openai/v1` |
| xAI | `https://api.x.ai/v1` |
| Ollama / LM Studio on your network | `http://<computer>:11434/v1` / `http://<computer>:1234/v1` |

## Safety model

- **Approval.** In the default `ask` mode every SSH command, file write, edit and web request waits for `y` / `n` / `a` (always, for this session). Edits and new files are shown before you decide. Reading, listing and searching files does not ask.
- **Secrets.** API keys, passwords and private keys are stored in the iOS Keychain (this device only). They are never written to the JSON settings files.
- **Host keys.** The first connection to a host records its key (the fingerprint is printed); later connections are refused if the key changes.
- **Workspace.** Without a project folder, file tools are confined to the app's Documents folder, visible in Files › On My iPhone › TermAI. With a project folder they act on the host with your SSH user's permissions, like any SSH session. Approvals are the guard there.
- **Network.** The app talks only to the endpoints and hosts you configure. Plain-`http` endpoints are allowed for LAN servers such as Ollama; the app warns when an API key would be sent over one.

SSH private keys must be Ed25519 or RSA in OpenSSH format.

## Development

```
TermKit/            Swift package
  Sources/TermCore  models, streaming client, agent loop, tools (no UI, builds on Linux)
    Tools.swift         the tool set the model sees
    Plan.swift          update_plan, the agent's checklist for long tasks
    ToolSet.swift       those tools plus the tools of MCP connectors
    MCP.swift           MCP client (Streamable HTTP, JSON or SSE replies)
    Shell.swift         terminal: SSH commands that keep the folder, on-device file commands
    TextTools.swift     exact-text edits, line numbering, glob patterns
    RemoteFiles.swift   file tools on an SSH host (POSIX sh scripts)
    Context.swift       context budget and /compact
    Anthropic.swift     the Anthropic Messages format
    Syntax.swift        the editor's colours: comments, strings, keywords, numbers by language
    ListeningPorts.swift  ports a server listens on, for Preview
  Sources/TermSSH   SSH connection on top of Citadel
    SSHTerminal.swift     a shell on a pseudo-terminal
    SSHPortForward.swift  a local port forwarded to the server (ssh -L)
App/                SwiftUI app
  RootView.swift        the chat with the menu (a sidebar on iPad), sheets and full-screen tools
  ChatView.swift        chat screen, transcript, folded activity and the plan
  Drawer.swift          the menu
  FilesView.swift       project/workspace browser and numbered previews
  FileEditor.swift      the file editor: line numbers, colours, key row, save with a conflict check
  ChangesView.swift     per-chat diffs, undo, SSH commit and push
  TerminalScreen.swift  the terminal (SwiftTerm)
  PreviewScreen.swift   the in-app browser over a forwarded port
  Themed.swift          forms and lists in the app's colours
  Panels.swift          new chat, chats list, environment and folder menus
  Composer.swift        input box, + menu, model and effort menu, chips, approvals
  Connectors.swift      Manage connectors
  Attachments.swift     photos and files from the pickers
  Glass.swift           Liquid Glass, with a material fallback before iOS 26
  SettingsView.swift    connection status, Always rules, notifications, themes, text size
  AppModel*.swift       state and actions, split by area
project.yml         XcodeGen project definition
scripts/            CI steps (ci.sh), app icon, CI failure reports
```

```sh
swift test --package-path TermKit      # unit tests (macOS or Linux)
xcodegen generate && open TermAI.xcodeproj
```

The remote file tools are tested by running their scripts through the local `/bin/sh`, so CI exercises them on both GNU (Linux) and BSD (macOS) tools.

Tests that talk to real services are skipped unless configured:

```sh
python3 TermKit/Tests/mock_server.py 8765 &
TERMAI_TEST_BASEURL=http://127.0.0.1:8765/v1 \
TERMAI_SSH_HOST=127.0.0.1 TERMAI_SSH_USER=me TERMAI_SSH_PASSWORD=… \
swift test --package-path TermKit

# an MCP server; CI runs this one against DeepWiki and publishes the output as mcp-live.txt
TERMAI_MCP_URL=https://mcp.deepwiki.com/mcp TERMAI_MCP_CALL=read_wiki_structure \
TERMAI_MCP_ARGS='{"repoName":"modelcontextprotocol/swift-sdk"}' \
swift test --package-path TermKit --filter MCPTests/testLiveServer
```
