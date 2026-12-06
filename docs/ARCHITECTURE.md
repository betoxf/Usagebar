# Usagebar architecture

Usagebar is a native macOS status-bar application with no project-operated backend and no embedded web runtime for its normal usage flow.

```mermaid
flowchart LR
    subgraph Local["Local Mac"]
        CLI["Provider CLI credentials"]
        Store["Encrypted Usagebar storage"]
        Services["Provider services"]
        VM["UsageViewModel"]
        UI["AppDelegate and status menu"]
        CLI --> Services
        Store --> Services
        Services --> VM
        VM --> UI
    end
    Services --> Claude["Anthropic usage API"]
    Services --> Codex["OpenAI usage API"]
    Services --> Kimi["Kimi Code usage API"]
    Services --> DeepSeek["DeepSeek balance APIs"]
    Services --> Qwen["QwenCloud console gateway"]
    Services --> Antigravity["Antigravity's local language server"]
    UI --> Releases["GitHub Releases API"]
```

## Component responsibilities

| Component | Responsibility |
| --- | --- |
| `JustaUsageBarApp` | SwiftUI entry point and settings scene. |
| `AppDelegate` | Creates the `NSStatusItem`, the usage panel and settings menu, provider images, switching, focus following, and release checks. |
| `UsagePanelView` | The panel a left or right click opens: one card per provider with its mark, plan, meters, and reset times. Clicking a card shows that provider in the menu bar; dragging or pressing and holding a card reorders providers across the panel, rotation, and menus; the ⋯ button opens the settings menu. |
| `SetupView` | The setup window: one row per tool, opened on first launch when nothing is signed in, or from the status item. While it is open, `checkForNewSignIns` looks for sign-ins every three seconds, only while someone is connecting a provider or the window is key. A click skips the discovery cache for that provider alone, for at most ten minutes. The z.ai and DeepSeek rows open in place to take a pasted API key. Clicking **Connected** offers **Disconnect**, which forgets what Usagebar saved for that tool and leaves a CLI's own sign-in alone; the tool stays out of Usagebar until it is connected again. |
| `ProviderSignIn` | Picks each provider's easiest connection: its CLI's login in Terminal, the claude.ai browser session, a key, or a download page. It reads no credentials. |
| `UsageViewModel` | UI state, cached credential availability, per-provider refresh scheduling, power-state handling, and launch at login. |
| `ProviderActor` | Serializes provider and credential storage work away from the UI actor. |
| `UsageRefreshPolicy` | Provider selection, refresh cadence, retry deadlines, and Retry-After parsing. |
| `ProviderHTTP` | Sends every provider and release request on a short-lived session and closes it when the last request finishes. |
| `TerminalAgentDetector` | Reads terminal sessions from the process table to tell which AI CLI is in use. |
| `ClaudeAPIService` | Selects Claude authentication mode and normalizes responses. |
| `ClaudeOAuthService` | Discovers Claude CLI credentials and fetches usage. It never refreshes Claude Code's token. |
| `CLIRenewal` | Asks Claude Code (`claude -p /usage`) or Codex (`codex app-server`) to renew its own sign-in when a refresh finds the access token expired, and Claude Code also in the token's last five minutes. It never sees or redeems a token. |
| `CodexAPIService` | Discovers Codex credentials, resolves the base URL, and normalizes usage. It never refreshes Codex's token. |
| `KimiAPIService` | Discovers Kimi Code CLI credentials, selects API or web-token authentication, and normalizes weekly plus five-hour usage. |
| `ZaiAPIService` | Discovers a z.ai API key saved in Usagebar or in the environment, Keychain, or local config files and normalizes quota windows. |
| `QwenAPIService` | Reads QwenCloud Token Plan usage (5-hour, weekly, and monthly windows) through the QwenCloud console's gateway, with the console session saved by `QwenAuthView`. Token Plan API keys cannot read their own quota. |
| `QwenAuthView` | Signs in to the QwenCloud console in a non-persistent web view and hands back its `qwencloud.com` Cookie header. |
| `DeepSeekAPIService` | Discovers a DeepSeek API key or DeepSeek Harness's account sign-in and normalizes the prepaid balance. |
| `AntigravityAPIService` | Reads the Google AI plan's Antigravity limits (one per model group, such as the weekly Gemini limit) from the language server of the running Antigravity app, on 127.0.0.1. It reads no Google credential. |
| `KeychainTool` | Reads a Keychain secret through `/usr/bin/security` without holding up other work when that tool has to ask. |
| `CredentialStorage` | Encrypts Usagebar-managed Claude browser-session data and optional Kimi, z.ai, DeepSeek, and QwenCloud credentials locally. |

## Runtime data flow

1. `UsageViewModel` discovers provider availability asynchronously on `ProviderActor` and publishes an in-memory snapshot for UI decisions. It repeats discovery on every manual refresh, and otherwise no more often than hidden readings refresh.
2. Enabled providers refresh concurrently on launch. If every display switch is off, only the displayed authenticated fallback refreshes.
3. One owned refresh task and one one-shot timer schedule the next due work. The normal interval is two minutes; Low Power Mode raises it to at least five minutes. Timers have 10% tolerance. That interval applies to readings on screen: the displayed provider, every enabled provider while they rotate, and all of them while the menu is open. Other enabled providers refresh five times less often, and immediately once they are shown.
4. Each provider tracks its last attempt, last successful update, and retry deadline. Failures back off from the normal interval up to 30 minutes. HTTP `Retry-After` deadlines are honored even for manual refreshes. A success clears the failure delay. A request that fails because the Mac is offline (no connection, lost connection, or a DNS failure) puts that provider on an offline list: the panel shows one "No internet connection" notice instead of an error on each card. While the list is not empty an `NWPathMonitor` waits for a network path; once a usable path has held for 3 seconds, those providers retry once, together, without their failure delay, however many path reports arrived meanwhile. The monitor stops when every provider is reachable again, so nothing watches the network otherwise.
5. Display or system sleep cancels pending requests and stops timers. Cancellation preserves credentials and previous readings. Wake refreshes only stale providers. Low Power Mode also pauses optional provider rotation.
6. A provider re-enabled in Display refreshes immediately unless a server cooldown is still active. Manual Refresh bypasses local delay and rediscovers credentials.
7. `AppDelegate` uses normalized usage and the credential snapshot to select a provider. It keeps at most one rendered image per provider, keyed by displayed values, appearance, backing scale, update badge, and display settings. Identical images are not reassigned.
8. The usage panel and the settings menu are built when they open, so reset countdowns and per-provider Last Updates labels are current without a UI timer. An open menu updates when usage or settings change.

UI state and drawing remain main-actor isolated. Provider services and encrypted credential storage share `ProviderActor`, a separate serial executor. Network awaits permit requests to overlap while keeping credential mutation serialized. No provider service is called by a drawing or provider-availability getter.

Requests use one ephemeral `URLSession` with no cookie storage or response cache. Requests that overlap share it, and the last one to finish invalidates it, so no HTTP/2 or HTTP/3 connection stays open between refreshes. A kept-alive connection wakes the process for keepalives and network-path updates; a new handshake per refresh costs less.

Claude and Cursor cache absent credentials briefly; Kimi caches credential discovery for 30 seconds but always rereads during usage fetches and inside its OAuth refresh lock. Explicit Refresh clears discovery caches. An unchanged Claude OAuth mirror is not rewritten, and the existing device-derived encryption key is reused in memory.

The browser login view owns a cancellable repeating timer. Dismantling the view stops polling, cancels scheduled extraction, stops navigation, and ignores late callbacks.

## Focus following

With Follow Active App on, the frontmost application selects the provider: Claude, ChatGPT or Codex, Cursor and Grok Bot (Cursor's agent app, on the same subscription), Kimi Code, ZCode (z.ai), DeepSeek Harness, and Antigravity (`com.google.antigravity`) map by bundle identifier or name. When Grok Bot is signed in to the same Cursor account, the menu titles the Cursor section "Cursor & Grok Bot"; Usagebar compares only the hashed account keys in Grok Bot's `sand-secrets.json`, never its tokens. Grok runs on the Cursor plan, so the Cursor entry, whose marks include xAI and Grok, stands for both, and Grok in front selects it. An AI company's menu bar helper or background agent, such as Codex's computer-use service (`com.openai.sky.CUAService`), is never followed, since it has no Dock icon. An AI app that turns active without a window of its own on screen (a helper, a companion panel) is followed only once it shows one, so the bar keeps the provider of the window the user is looking at; each refresh also restores the frontmost AI app's provider if the bar drifted from it. Any other application, including a terminal whose CLI has ended, leaves the last provider on screen and lets rotation resume; a manual click overrides it until the next AI app or CLI comes to the front.

An application that is not mapped is checked for terminal sessions. `TerminalAgentDetector` lists pseudo-terminals by last input time, which is how `w` measures idle time, and reads the foreground processes of the most recently used session that the application hosts. A session with another application bundle among its ancestors belongs to that application; sessions under a detached server such as tmux or iTermServer count for any application that hosts a terminal. The launch path and arguments identify Claude Code, Codex, Cursor Agent, Kimi, DeepSeek Harness (`dsh`), `deepseek-tui`, Qwen Code, and Grok, which selects Cursor. For Claude Code, `ANTHROPIC_BASE_URL` in the process environment selects z.ai, Kimi, DeepSeek, or Qwen (`qwencloudapi.com`) when it points at their gateway, and no provider when it points at another one.

The check runs when an application comes to the front and repeats off the main thread while that application hosts terminals: every three seconds at first, every six once the application has been in front for about fifteen seconds, and every ten in Low Power Mode. It stops while the display sleeps and when fewer than two providers can be shown. It needs no Accessibility, Automation, or Screen Recording access, and nothing it reads is stored or sent.

## Credential discovery

Claude priority is: Usagebar's encrypted OAuth mirror, `~/.claude/.credentials.json`, the `Claude Code-credentials` Keychain item through `/usr/bin/security`, direct Keychain lookup, then the Usagebar-managed browser session fallback. The plan on Claude's card comes from `subscriptionType` and `rateLimitTier` in those credentials. A mirror saved before Usagebar kept them has no plan, so the Keychain is read once per launch to fill it in. The mirror holds the access token only, never Claude Code's refresh token.

Usagebar never refreshes Claude Code's or Codex's OAuth tokens. Both CLIs rotate their refresh token on every refresh, and OpenAI's work only once, so a refresh by Usagebar would leave the CLI with a dead refresh token and sign it out. When a token has expired, or the usage endpoint rejects it, Usagebar rereads the CLI's own credentials once. Claude Code's access token lasts hours while its sign-in lasts weeks, so if Claude Code still holds a refresh token whose `refreshTokenExpiresAt` hasn't passed, Usagebar asks Claude Code to renew the token and offers no login. Codex works the same way: its access token's JWT `exp` lasts days, and while `auth.json` holds a refresh token an expired one is renewed by Codex. Any refresh, the timer's included, that finds Claude Code's or Codex's token expired has `CLIRenewal` ask that CLI to renew its own sign-in, and Usagebar then rereads the CLI's credentials. Claude Code treats a token in its last five minutes as expired, so a refresh within four minutes of expiry asks it too and keeps using the current token if nothing newer appears; only a later `expiresAt` counts as renewed. The card shows that it is waiting for the CLI only after a renewal has failed, keeping the last reading; the refresh timer then checks again at the normal pace, and Usagebar sends no request with the expired token. For Claude Code it runs `claude -p /usage --output-format json --no-session-persistence --strict-mcp-config --allowed-tools "" --settings '{"disableAllHooks":true}'` with `DISABLE_AUTOUPDATER=1`, in an empty `Usagebar Claude Renewal` folder in the user's temporary directory. `/usage` reads the plan's usage with Claude Code's own OAuth refresh on, so Claude Code renews an expired token and saves it to its Keychain item or credentials file before answering. Print mode shows no folder-trust prompt; the command makes no model call (zero turns, no cost), saves no session, and runs no hooks or MCP servers. Claude Code keeps an empty folder for that directory under `~/.claude/projects`, as it does for any folder it runs in. Usagebar reads only the JSON result's `subtype` and `is_error`. For Codex it starts `codex -s read-only -a never app-server` and sends `initialize` and `account/rateLimits/read` over JSON-RPC on pipes; Codex renews a stale token before it answers and writes it to its own `auth.json`, and Usagebar reads only the answer's id. Both CLIs are found the way **Sign In Again** finds them, with the CLI's folder and the usual Node homes on their `PATH`. The process ends once it answers, after 20 seconds for Claude Code or 10 for Codex, or when the refresh is cancelled. After a renewal, the CLI is not asked again for 5 minutes. After a failure, refreshes on their own wait 20 seconds, then double the wait each time up to 30 minutes; opening the panel or clicking **Refresh** waits only 20 seconds. Refreshes that need a renewal while one runs wait for it instead of starting another. A sign-in with no refresh token, or one past `refreshTokenExpiresAt`, still offers **Sign In Again** instead. A login is offered only on positive evidence: no refresh token in the CLI's own copy, `refreshTokenExpiresAt` already passed, or an unexpired token the server rejects. Otherwise the card keeps the last reading, says the CLI's sign-in expired, and offers **Sign In Again**, which runs `claude auth login`, `codex login`, `cursor-agent login` or `kimi login` in Terminal. Cursor and the Kimi Code CLI get the same card and button. Cursor waits for Cursor or Cursor Agent to renew a token whose `exp` has passed after a fresh read, without a request, and counts as expired only when Cursor rejects it; Kimi when its CLI login can't be refreshed or is rejected, and only when it was signed in through its CLI (a pasted key or web token keeps Kimi Code Setup). The sign-in script deletes itself when the login ends, however it ends; Usagebar watches that one file with a kqueue source rather than polling, stops watching after 15 minutes, and then retries that provider alone without its failure delay. Opening the panel while Claude's, Codex's or Cursor's sign-in is expired also retries it. Usagebar itself sends nothing for an expired token, but for Claude Code and Codex a renewal, as above, makes the CLI send its own requests to its provider.

Codex reads `${CODEX_HOME}/auth.json` or `~/.codex/auth.json`. It reads `chatgpt_base_url` from `${CODEX_HOME}/config.toml` when present and otherwise uses `https://chatgpt.com`.

Cursor reads the `cursorAuth/accessToken` JWT from Cursor's `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, opened read-only. Cursor 3.28 and later encrypt that value at rest, and an expired value is skipped too, so Usagebar then reads Cursor Agent's `cursor-access-token` Keychain item (account `cursor-user`) through `/usr/bin/security`, which created it and reads it without a dialog. Neither token is stored or refreshed by Usagebar.

Kimi priority mirrors CodexBar: a saved or `KIMI_CODE_API_KEY` API key, a Kimi Code CLI OAuth credential from `${KIMI_CODE_HOME}/credentials/kimi-code.json` (default `~/.kimi-code/credentials/kimi-code.json`), then a saved or `KIMI_AUTH_TOKEN` `kimi-auth` web token. Usagebar refreshes an expiring CLI access token through Kimi Code's OAuth endpoint and atomically writes the rotated token bundle back to the same CLI-owned file with mode `0600`. The refresh coordinates with Kimi Code's `oauth/kimi-code.lock` convention so concurrent CLI and menu-bar refreshes do not overwrite one another.

z.ai reads an API key saved in Usagebar, then `Z_AI_API_KEY`, `ZAI_API_KEY`, or `ZHIPU_API_KEY` from the environment, then a Keychain item named `user.z-ai-api-key`, `openclaw.zai-api-key`, `Z_AI_API_KEY`, or `ZAI_API_KEY`, then `~/.zai/config.json`, `~/.config/zai/config.json`, or `~/.config/codexbar/config.json`. Usagebar finds the Keychain item from its attributes, which never raise a dialog, and reads the secret through `/usr/bin/security`, never in process. That tool created the item, so it reads it without asking, and a permission granted to it survives app updates; one granted to Usagebar's ad hoc signed binary is lost with every build. If the tool does have to ask, Usagebar waits at most 1.5 seconds, leaves the dialog for the user, and carries on with the other providers. An answer is picked up by the next lookup, and after a refusal only **Refresh** asks again. A key that was found is kept until **Refresh** or until z.ai rejects it.

DeepSeek priority is: an API key saved in Usagebar, `DEEPSEEK_API_KEY` from the environment, the same key in DeepSeek Harness's `${DSH_HOME}/.credentials.yaml` (default `~/.dsh/.credentials.yaml`), a top-level `api_key` in `~/.deepseek/config.toml`, then the `deepseek-account-platform/default` account grant in Harness's file. That config file can hold other providers' keys, so its key is skipped when `provider` or `base_url` names another provider, and sections are never read. Harness's key is read outside its `records:` section for the same reason. An API key uses DeepSeek's documented balance endpoint. The account grant uses the private endpoint behind Harness's own account page, and only when the grant's issuer is `https://platform.deepseek.com`, so a private deployment's token never reaches DeepSeek. These sources are read on every use, and Usagebar never writes to Harness's or `deepseek-tui`'s files or refreshes their credentials; a rejected account token stays for Harness to handle. DeepSeek is prepaid, so its reading is an amount rather than a percentage, and a request that fails keeps the last amount, or `--` before the first, instead of showing an empty balance.

Antigravity keeps its Google sign-in encrypted with its own Keychain key, and Usagebar does not read it. Antigravity counts as connected when `Antigravity.app` is in `/Applications` or `~/Applications` and `~/.gemini/antigravity` exists. While Antigravity runs, its language server writes `~/.gemini/antigravity/daemon/hub_<port>.json` (mode `0600`) with its process id, local HTTP port, and a per-launch CSRF token. Usagebar reads the newest such file whose process id is still alive and is Antigravity's `language_server`, so the token goes only to the process that issued it, and calls `RetrieveUserQuotaSummary` and `GetUserStatus` with that token in `X-Codeium-Csrf-Token`. Only the limits and the plan tier's id are kept; the name, email, and picture in the status answer are ignored. While Antigravity is closed there is nothing to ask, so the card shows the last reading and offers **Open Antigravity**; the check is a local file read, so it repeats at the normal pace instead of backing off, and an Antigravity opened from the Dock appears at the next refresh.

## Network boundaries

| Purpose | Default destination |
| --- | --- |
| Claude OAuth usage | `https://api.anthropic.com/api/oauth/usage` |
| Claude browser-session usage | `https://claude.ai/api/organizations/{orgId}/usage` |
| Codex usage | `https://chatgpt.com/backend-api/wham/usage` |
| Cursor weekly allowance | `https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus` |
| Kimi Code usage | `https://api.kimi.com/coding/v1/usages` |
| Kimi Code OAuth refresh | `https://auth.kimi.com/api/oauth/token` |
| Kimi web-token usage fallback | `https://www.kimi.com/apiv2/kimi.gateway.billing.v1.BillingService/GetUsages` |
| DeepSeek balance with an API key | `https://api.deepseek.com/user/balance` |
| DeepSeek balance with a Harness sign-in | `https://platform.deepseek.com/api/v0/users/get_user_summary` |
| Update discovery | `https://api.github.com/repos/betoxf/Usagebar/releases/latest` |
| z.ai quota | `https://api.z.ai/api/monitor/usage/quota/limit` |
| QwenCloud sign-in and console page (session token) | `https://home.qwencloud.com/analytics/token-plan?region=ap-southeast-1`, `https://home.qwencloud.com/tool/user/info.json` |
| QwenCloud Token Plan usage and plan | `https://cs-data.qwencloud.com/data/api.json` (private console gateway) |
| Antigravity limits and plan (local only) | `http://127.0.0.1:<port>/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary` and `.../GetUserStatus`, on the port Antigravity's daemon file names |

A configured Codex base URL changes the Codex usage destination. When `CLIRenewal` asks Claude Code or Codex to renew a sign-in, that CLI sends its own requests to its provider (its token and usage endpoints); Usagebar does not see them. Provider-private endpoints or payloads can change independently.

## Local persistence

| Data | Storage |
| --- | --- |
| Display preferences | `UserDefaults` through `@AppStorage` |
| Provider order | `UserDefaults` (`providerOrder`): provider names only. |
| Disconnected tools | `UserDefaults` (`disconnectedProviders`): provider names only. |
| Launch at login | `SMAppService.mainApp` |
| Last Cursor weekly reading | `UserDefaults`: the percentage and reset time only, so a failed weekly request keeps showing it until it resets. |
| Last Antigravity reading | `UserDefaults` (`antigravityLastReading`): each limit's group, window, percentage and reset time, and the plan name, so a closed Antigravity still shows them after Usagebar relaunches. Dropped once every limit has reset, or on **Disconnect**. |
| Terminal sign-in | A `.command` file in the temporary directory that holds only the provider's login command and deletes itself when it finishes. |
| Claude browser-session data, OAuth mirror, optional Kimi credential, z.ai and DeepSeek API keys, and the QwenCloud console Cookie header | `~/Library/Application Support/JustaUsageBar/credentials.enc` |
| Provider CLI credentials | Provider-owned files or Keychain items; Kimi OAuth tokens may be refreshed in place, while other provider credentials are read only |

Usagebar-managed credential data uses AES-256-GCM with a key derived from the Mac hardware UUID and an application salt.

Homebrew updates use a quit-first handoff. Usagebar checks release and cask state while running, starts its bundled update helper, and terminates before Homebrew replaces the app. The cask quits any remaining old process and opens the installed replacement. The bundle also prohibits multiple instances, so a second copy cannot create another status item.

The primary interface is AppKit for precise status-item drawing; SwiftUI is used for settings and authentication. The app runs as `LSUIElement`, so it has no normal Dock icon while running, but the application icon remains visible in Finder and installation surfaces.

Provider changes must keep discovery inside services, raw payload parsing provider-specific, published state in `UsageViewModel`, and menu rendering based on normalized models. New storage or network destinations require documentation and security review.
