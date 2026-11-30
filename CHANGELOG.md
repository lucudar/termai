# Changelog

## 0.7.0

- **Chat redesign**: accent-folder shell hero, quietly cached SSH Git branch/uncommitted counts, starter cards, recent chats with All chats, and a connection dot in the place pill.
- **Activity timeline** with per-action state, output/error previews, three-line mini diffs and expandable tool output; plans have a thin progress bar. Live groups show elapsed time and remain collapsible.
- **Queue and composer**: removable dashed Next chips use the existing inbox, compact model/effort and permission/context controls with 44-point targets, and an outlined Stop while working (Return or the queue button adds another prompt).
- **Approval bottom card**: full scrollable commands and edit previews, advisory risk tags, agent explanations when provided, scoped Always or an explicit disabled row, Allow once/Deny and the existing typed y/n/a or redirect flow. Risk hints never grant permission.
- Offline `-demoActivity` (also CI's activity screenshot), `-demoApproval`, `-demoHome` and `-demoQueue` cover the redesigned states.

- **Files tab** between Chat and Terminal: browse the SSH project or This iPhone, folders first with sizes, breadcrumbs, Up, refresh and recoverable errors. SSH Git projects show a branch/change chip and status badges. Numbered UTF-8 previews are capped at 200 KB, with attachment-to-chat and open-in-Terminal actions.
- **Changes** from the composer chip or chat toolbar: per-session/per-turn file-tool snapshots, collapsible unified diffs, +/- counts, confirmed undo of the last turn or all changes, and model-visible reversion notes. Undo protects external edits and skips binary/unreadable/over-512-KB snapshots. New sidecars preserve the saved Session format; shell/MCP edits are not tracked.
- **Commit & push** on SSH Git projects, with a prefilled message, explicit confirmation, literal/quoted tracked paths, a clean-index check and visible output/errors. Undo history survives commits and failed pushes.
- Offline `-demoFiles` and `-demoChanges` screenshots; CI now captures Graphite and Frost too.

## 0.6.0

- **Graphite**, the new default theme: cool graphite with an ice-cyan accent kept for the main action, flat background, neutral prompt bubbles. **Frost** is its light twin. A theme still on Desktop Dark moves to Graphite once; Settings switches back.
- **Header**: the chat title with where it runs under it (`web1 · app`). Tap it to switch environment or folder. The chips row under the composer is gone; permissions and the context ring sit inside the composer.
- **New chat**: the place set like a prompt (`web1:~/app`), three first prompts that fit it (project, server or iPhone), and the latest chats.
- **Approvals**: one accent action (Apply, Run, Write, Allow) and a neutral Deny. *Always* now covers only what it names: one command (`git status`, not `git push`; chained and privileged commands never), edits in the project folder, one web host or one connector tool, for the rest of the chat. Typing in the composer during an approval declines and tells the agent what to do instead; the rest of that tool round is skipped.
- **Queue**: send while the agent works. The message joins after the current step, or keeps the run going when it would stop. Stop shows only while nothing is typed.
- **Retries**: rate limits, overloaded gateways (429, 5xx, 529) and dropped connections are retried after 1, 3, 8 and 15 seconds, when nothing had arrived yet; the transcript says so.
- **Prompt caching** for Anthropic and Claude through OpenRouter: the system prompt, tools and history are marked cacheable, so long runs re-read them instead of paying for them again. A gateway that rejects `cache_control` gets the request again without it.
- Plan without strike-through: done steps quiet with a tick, the current one bold with an accent dot. The folded activity sits on the background instead of a card.
- Chat titles in the Chats sheet no longer take the accent colour.

## 0.5.0

- **Plans**: for multi-step work the agent writes a short plan (`update_plan`) and keeps it current, without asking for approval. One message can take up to 100 tool rounds.
- **Folded activity**: each turn's reasoning, tool calls and notes fold into one progress line with the plan under it; tap it to see every step. The prompt, the final answer and errors stay in view.
- **Cleaner chat**: an empty new chat instead of the home cards. The sidebar is gone; saved chats open from the clock button.
- **Two chips**: environment and folder in one, permissions and the context window (with Compact) in the other. Menus no longer get iOS 26's tinted capsules, so nothing is cut off.
- **Keyboard**: a button in the composer and a pinned key in the terminal put it away, and tapping or dragging the chat or the output does too, so the tabs are always reachable.
- **Files**: the document picker is presented by UIKit directly. Each file shows *Reading…*, then its type and size, and a line over the input says it was attached or what went wrong, with a haptic. Before, errors were hidden while no gateway was set up.
- A `!command` shows in the transcript as you typed it.

## 0.4.0

- Liquid Glass (iOS 26 SDK, Xcode 26): glass composer, chips, approval card, sidebar, home cards, terminal bar; material fallback on iOS 17-25.
- Files attach again: system document picker that copies the file in (iCloud included), one sheet router, menus present after they close, reading off the main thread, PDF text, errors shown.
- Chat and Terminal are separate tabs. The terminal runs your own commands over SSH (keeps the folder between commands) or file commands on This iPhone, with a key row; "Ask the agent" sends the last output to the chat.
- Manage connectors: remote MCP servers (Streamable HTTP, bearer token, headers), presets DeepWiki, Context7, GitHub; their tools are offered to the agent, read-only ones run without asking.
- Markdown in answers, home launch cards, Settings is a tab.
- Each CI build has its own build number (the run number) and shows it with the commit at the bottom of the home screen. The release adds a versioned IPA, `build-info.txt` (strings checked in the binary) and a live MCP check against DeepWiki.

## 0.3.0

Desktop-style panels and gateway settings.

- **New layout**: a header with the session title, a sidebar with new session, search, recent sessions and the active gateway, and a home screen with the folder, the environment and the last session.
- **Composer**: a rounded input with a **+** menu (photos, files, folder, slash commands, run a command), the model picker with an **Effort** submenu, a send/stop button, and chips for the environment, the folder, permissions and a context ring.
- **Gateways**: auth scheme (Bearer or `x-api-key`), custom headers, stream idle timeout, model discovery from `/models`, a model list that overrides it, a default effort, and *Always start with the default model*.
- **Effort** (`/effort`): sent as `reasoning_effort`, as OpenRouter's `reasoning` object, or as `output_config.effort` in the Anthropic format; Auto sends nothing.
- **Anthropic format**: a gateway can speak Anthropic's `/messages` instead of `/chat/completions`, with tool use, images, thinking blocks kept through tool calls, `anthropic-version` (overridable by a custom header) and a max output tokens setting. `api.anthropic.com` picks it automatically.
- **Attachments**: photos go to vision models as images, text files are inlined, other files land in `Inbox/`.
- **Desktop Dark** theme, now the default; the terminal themes keep the monospaced CLI look.
- CI regenerates the app icon, publishes each `main` build as the **latest** release, and opens an issue with the errors when a build fails.
- Settings, gateways and sessions from 0.1 and 0.2 load unchanged.

## 0.2.0

Claude Code-style tools.

- **Project folder on the SSH host** (`/cd <path>`, or *Project folder* in the host settings). File tools work there and commands start there. `AGENTS.md` / `CLAUDE.md` from the folder go into the system prompt.
- **`edit_file`**: exact-snippet replacement with a uniqueness check, `replace_all`, and a red/green diff in the transcript and in the approval prompt.
- **`grep`** (regex, glob filter, ignore case) and **`glob`** (`**/*.swift`, `{a,b}`, `[!x]`), locally and on the host (ripgrep when present, `grep -E` otherwise).
- **`read_file` with `offset` / `limit`** returns numbered lines for long files.
- **Context management**: `ctx N%` in the usage line, a per-profile context window, automatic shortening of old tool output, and `/compact` to continue from a summary.
- **Reasoning display**: `reasoning_content` / `reasoning` deltas show as a collapsible `✻ thinking` block.
- **Background grace**: a run keeps going for about 30 seconds after you leave the app.
- Settings and sessions from 0.1 and 0.2 load unchanged.

## 0.1.0

First version: OpenAI-compatible streaming chat, agent loop, SSH commands, on-device workspace files, web fetch, approvals, themes, sessions.
