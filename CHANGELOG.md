# Changelog

## 0.13.0

A redesign in the manner of the chat apps people know.

- **Menu**: back to a plain list, larger: the name, *New chat* in the accent, Chats, Files, Terminal, Preview, Changes and Connectors, then *Recents* as titles, and at the bottom an account line (the gateway's initial in a circle, the gateway and the model) that opens Settings.
- **Composer**: a solid card with a hairline edge and a soft shadow instead of glass; the send button is a rounded square in the accent, faded until there is something to send. A new chat asks *How can I help you today?*.
- **First prompts**: chips with a symbol over the composer of a new chat instead of three grey rows under the greeting.
- **Bar**: solid over the chat, so a message scrolling under the title no longer shows through it.
- CI: a shot that is still a blank screen after half a minute is reported with a sample of where the app is stuck.

## 0.12.0

- **Edit a sent message**: a long press on your message has *Edit*, *Send again* and *Copy*. Edit takes the chat back to just before the message: what came after leaves the chat and the model's context, and the words return to the composer to change and send. When the agent changed files since, *Edit and undo N file changes* puts those files back too (it stops, and leaves the chat alone, if a file was changed elsewhere). *Undo* over the composer brings the chat back until the next send. ⌘E edits the last message.
- **Stop gives the message back**: stopping before any answer or tool call puts the message back in the composer, as if it had not been sent.
- **A new menu**: wider (most of the screen on a phone), with larger lines. At the top, a search over the chats and a card with where the agent works (server or this iPhone, folder, model) that switches them. Then a filled *New chat*, and Files, Terminal, Preview and Changes as tiles with what each holds (the folder, *Running*, the port, how many files). Chats are grouped as Today, Yesterday, This week and Earlier, with the age on the right and the open chat marked; *All* opens every chat. The moon or sun in the corner switches light and dark.

## 0.11.0

What you would do on a computer next to the agent now works on the phone.

- **Terminal**: a real shell on the SSH environment, on a pseudo-terminal (SwiftTerm), so `vim`, `htop`, `less`, `tmux` and `git add -p` work. Esc, ctrl, tab and the arrows over the keyboard; a hardware keyboard works as is. The shell keeps running when the screen closes, on a connection of its own. `!vim file` and other full-screen commands typed in the chat open it. *Ask the agent about the screen* puts what it shows into the message. In the menu, `/terminal` and ⌘T.
- **Preview**: a web app running on the server opens in a browser in the app, through a port forwarded over SSH, so a dev server on the server's `localhost` works without opening it to the internet. The port menu lists what the server listens on. In the menu, `/preview [port]` and ⌘⇧P.
- **Edit files**: the pencil on a file in Files opens an editor with line numbers, colours for about twenty languages, find and replace, undo and a key row (tab, brackets, quotes, operators). Save (⌘S) checks the file did not change on the server since it was opened.
- **iPad and keyboards**: the menu is a sidebar on iPad, the chat keeps a readable width, and there are shortcuts for a new chat, chats, send, stop, allow and deny, Files, Changes, Terminal, Preview and Settings (hold ⌘ to see them).

## 0.10.2

- **Bar**: the chat's title and place sit on a firm edge, so the text scrolling under them no longer shows through the two lines.
- **Sheets are solid**: Chats at half height no longer lets the chat under it show through the list.
- **Forms in the app's look**: Settings, the gateway, SSH and connector editors, Connectors, Chats and Open folder put their rows on cards over the theme's page instead of the system's greys. Section titles in Settings read as titles again, not as rows.
- **Always allowed** rules are compact rows with *Revoke* in one colour; *Revoke all* shows once there are two or more. The version moved under the last card.
- **Send** is a grey circle until there is something to send; the accent marks only an action that is ready.
- **Plan**: a finished plan is one quiet line, *Plan done 3/3*, instead of a full accent bar over the answer. The time joins the step count (*4 steps · 0:16*).
- The open chat stands out in the menu's Recents.

## 0.10.1

- **New chat and Delete chat**: the pencil in the bar and *New chat* in the menu start a new chat; the one you were in stays under Recents. *Delete chat* is in the title's menu and on a long press of a chat in the menu: the chat goes, a new one starts, and *Undo* brings it back for five seconds. After the open chat is deleted the app also starts with a new chat next time. *New topic* (a fresh context in the same chat) moved to the title's menu, next to *Share chat*; `/new` still does it.
- **One mode chip**: next to + the composer says how the agent works, and its menu is the one place to switch: *Ask before acting*, *Plan mode* or *Bypass permissions*. Plan mode keeps the permissions that were on before it, and the agent builds with them once the plan is ready. The same menu compacts the context. The + menu no longer has permissions or compacting: it only adds things to a message.
- **Design**: *New chat* leads the menu with the accent on it, the menu's symbols share one size and the text colour, and the menu casts a soft shadow on the chat. The model's name sits next to the send button.
- **App icon**: the mark in the paper colour on the clay accent, instead of the terminal prompt.
- CI screenshots: a shot that caught only the blank launch screen is taken again, and pictures an older build left on the release are removed.

## 0.10.0

- **A chat app, not a terminal**: the look follows the Claude app on iPhone. Warm paper in light mode and warm charcoal in dark, a clay accent, and the monospaced face kept for code and commands. The appearance follows iOS, or is set to Light or Dark in Settings (`/theme system|light|dark`). The terminal themes are gone.
- **The Terminal tab is removed**, and the tab bar with it: the chat is the whole screen. `!command` in the composer still runs a command on the SSH host yourself, and the agent runs commands as before.
- **Menu**: the button on the left of the bar, or a swipe from the left edge, opens a side menu with New topic, Files, Changes, Connectors, the latest chats, All chats and Settings. Files opens as a sheet; *Ask about this file* attaches the file and returns to the chat.
- **Messages**: yours sit in a bubble on the right; answers are set across the width in a serif reading face. Headings, bullet and numbered lists, task boxes, quotes, rules and tables are drawn as such, and code sits in a box with a copy button. Under an answer: copy it, and for the latest one, try again.
- **New chat**: the mark, a greeting by the time of day, where the agent works (tap to switch) and three first prompts.
- **While it works**: one quiet line with the mark turning, the time and a chevron that unfolds the steps. The mark rests under the latest answer. A new topic shows as a divider.
- **Composer**: the model's name with a chevron, a round send button in the accent colour, and the keyboard's capitals and spelling for messages (commands are typed as they are). The + menu keeps what goes with a message; New topic is in the bar.
- The system prompt tells the model that Markdown is rendered. Settings and chats from earlier versions load unchanged; a theme saved by an older version counts as following iOS.

## 0.9.0

- **One chat**: the app opens the chat you were last in instead of an empty one, and it goes on for good. **New topic** (the + menu, or `/new`) clears what the model remembers and leaves a mark in the chat; standing Always answers end with the topic. A context that is 75% full after a task is compacted by itself. Past 400 rows the older part of the chat moves under History, the clock button.
- **Composer**: two rows in one card. The text has the full width; under it sit +, the Plan/Build chip, the model, permissions with the context ring, and send. The + menu also opens New topic, History and Settings.
- **Plan mode**: with *Plan first* (the chip, Settings or `/plan`) the agent may only read, search and run read-only commands until it has a plan. Then it switches to building by itself, or, with that switch off, shows the plan and asks: Build or Keep planning. `/build` goes back to building straight away. The chip switches a running task too.
- **Gateways**: the address field starts empty; `https://` is put in front only when no scheme is typed (also in `/setup`). **Test models** sends one short request to every model of the gateway, four at a time, and lists which answered and how fast (total and first token), fastest first, with the error for the ones that failed. Tap one that answered to make it the default.
- **Dynamic Island and Lock Screen**: a running task is a Live Activity with the step the agent is on, the plan's progress and the time; it says so when an approval is waiting and ends with done, failed or stopped. *Keep working in the background* plays silence while a task runs so iOS does not suspend it. Both are switches in Settings.
- **More the agent can do**: `web_search` (DuckDuckGo, no key), `http_request` (any method, headers and a body, for APIs and webhooks), `remember` / `forget` (lasting notes it sees in every topic; `/memory`, and Memory in Settings to edit them), `delete_file` and `move_file` in the on-device workspace, `copy_to_clipboard` and `open_url`. One message can take up to 200 tool rounds. `http_request`, `open_url`, deleting and moving are asked about every time.
- Settings and chats from earlier versions load unchanged; the new switches are kept apart from the settings file.

## 0.8.0

- **Minimal design**: three tabs (Chat, Files, Terminal); Settings opens from the gear in Chats. One header button, a plain new-chat home, flat timeline and one-line plan keep attention on the task. A changes pill opens review above the composer.
- **Approvals**: a shorter card with the command, risk and Allow/Deny; redirect through the composer instead of a second input.
- **Files**: plain folder list with local name filtering and change dots; a full-screen numbered viewer with Ask and Terminal actions.
- **Changes**: totals in the title, edge-to-edge diffs without file headers or disclaimers, Undo in the toolbar, and one Commit & push action.
- **Settings**: compact value rows, status dots and Done, retaining connections, scoped rules, appearance and notifications.
- **Notifications**: Allow once / Deny for the exact pending approval, with authentication for Allow and a short background grace. Privileged, destructive, risk-tagged, chained/redirected and unknown/broad commands never get quick Allow; stale alerts do nothing. Other requests can be reviewed in the app.

## 0.7.0

- **Safety**: standing approval rules are bound to the verified SSH host and physical project folder, with safer command prefixes and truthful permission summaries. SSH failures stop remote runs instead of falling back to on-device tools. On-device paths stay inside the workspace; shell counts, streaming event framing/completion and schema/reasoning-aware context budgets are checked.
- **Persistence**: coalesced progress saves, immediate prompt/background snapshots and queued prompt recovery. Corrupt JSON is preserved with load warnings; Keychain updates no longer delete working credentials before a replacement succeeds, and failures are surfaced.
- **Files tab**: browse the SSH project or This iPhone, folders first with sizes, breadcrumbs, Up, refresh and recoverable errors. SSH Git projects show branch/change chips and status badges. Numbered UTF-8 previews are capped at 200 KB, with attachment-to-chat and open-in-Terminal actions.
- **Changes**: per-chat/per-turn file-tool snapshots, unified diffs, +/- counts and confirmed undo of the last turn or all changes. Undo protects external edits and skips binary/unreadable/over-512-KB snapshots. Sidecars preserve the saved Session format; shell, terminal and MCP edits are not tracked. SSH Git projects offer confirmed **Commit & push** with a clean-index check and visible output/errors; undo history survives commits and failed pushes.
- **Chat redesign**: accent-folder shell hero, cached SSH Git branch/uncommitted counts, starter cards, recent chats and a connection dot. Collapsible live activity shows elapsed time, per-action state, output/error previews and mini diffs; plans have a progress bar.
- **Composer and approvals**: removable Next chips, compact model/effort and permission/context controls, and an outlined Stop that stays a stop while typing. Approval cards show full scrollable commands, diffs, explanations and advisory risk tags; Allow once, Deny, scoped Always and typed y/n/a or redirects remain. Risk hints never grant permission.
- **Settings**: gateway status/model counts and discovery latency (lazy eight-second checks, cached for five minutes), environment connection/last-seen state, and **Always allowed** with individual revoke and Revoke all. Theme swatch cards replace the picker.
- **Notifications**: opt-in local alerts when an inactive app's task finishes, fails or needs approval. Denied authorization leaves the switch off with an explanation; tapping opens TermAI. The existing limited iOS background grace is unchanged.
- **Text size**: system Dynamic Type plus an in-app 85–130% slider, including monospaced terminal/code output. Existing settings and hosts load with notifications off, normal text scale and no last-seen time.
- **Chats**: background search across all saved titles and message text, title matches first, with 60-result pages and Show more. Swipe deletion offers **Undo** for five seconds; final deletion (also on background) removes the chat and its Changes sidecar.
- **CI**: safe rolling-release asset replacement and in-place preview-branch prereleases, covered by mocked release tests. Offline screenshots cover Graphite/Frost, home, activity, queue, approvals, Files, Changes and Settings with two Always rules (`-demo -demoSettingsRules`).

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
