# Changelog

## [1.18.0](https://github.com/betoxf/Usagebar/releases/tag/v1.18.0) — 2026-12-22

- Give the panel a new look. In dark mode on macOS 26 and later it's Liquid Glass; the light panel stays solid. Cards are rounder, and the header shows the app's icon with the last update under the name, with **Refresh** and **⋯** side by side.
- Stop using CPU after the panel is closed during a refresh. The refresh icon kept animating out of sight, at about 12% of a core, until the panel was opened again.

## [1.17.0](https://github.com/betoxf/Usagebar/releases/tag/v1.17.0) — 2026-12-22

- Add Antigravity. Usagebar shows your Google AI plan's limits, with a row for each model group and window, read from the Antigravity app on your Mac while it's open. While it's closed, the card keeps the last reading and offers **Open Antigravity**. Usagebar never reads Antigravity's Google sign-in.
- Hide Antigravity's Claude and GPT limits with **Hide Claude/GPT** on its card. The menu bar then follows the Gemini limits only, and Usagebar remembers the choice across launches.
- Open the panel when Usagebar was launched hidden. Clicking the menu-bar item did nothing until the app was relaunched.

## [1.16.0](https://github.com/betoxf/Usagebar/releases/tag/v1.16.0) — 2026-11-30

- Reorder providers directly in the panel. Grab and drag any provider card up or down (or hold briefly to lift it) to arrange your tools in the order you want. Your custom order is saved across launches and applies to the panel cards, menu-bar rotation, and the **Display** and **Last Updates** menus, while keeping hidden or disconnected providers in their existing spots.

## [1.15.1](https://github.com/betoxf/Usagebar/releases/tag/v1.15.1) — 2026-11-26

- Keep Claude Code and Codex readings current without opening the panel. Usagebar now asks Claude Code to renew its sign-in a few minutes before the access token expires, and asks either tool as soon as a refresh finds the token expired, so the card no longer says it's waiting for a renewal until you click. The waiting note appears only when a renewal fails, and Usagebar backs off, up to half an hour, while it keeps failing.

## [1.15.0](https://github.com/betoxf/Usagebar/releases/tag/v1.15.0) — 2026-11-25

- Stop asking you to sign in to Claude Code or Codex again after a few idle hours. Their access tokens expire every few hours, but their sign-ins last weeks. When only the token has expired, the card keeps your last reading and says it's waiting for the tool to renew it, with no login button. **Sign In Again** appears only when the sign-in itself has ended, and it runs `claude auth login` or `codex login` in Terminal. Cursor and Kimi Code get the same button.
- Renew an expired Claude Code or Codex sign-in without opening the CLI. When you open the panel or click **Refresh**, Usagebar runs Claude Code's `/usage` or asks Codex's `codex app-server` for your limits, so the CLI renews its token itself and saves it where it always does. Usagebar still never uses their refresh tokens, nothing is sent to a model, and no session or terminal is opened.
- Show one "No internet connection" notice instead of an error on every card, keep the last readings, and refresh on its own when the Mac is back online.
- Open the panel with either click on the menu-bar item. Pick the provider to show in the bar from the panel; clicking the item no longer switches providers.

## [1.14.3](https://github.com/betoxf/Usagebar/releases/tag/v1.14.3) — 2026-11-14

- Give the panel a solid background and cards that match the Connections window, instead of the blurred desktop behind it.
- Draw the Usagebar mark in the panel's header with a bolder line, so it holds up in light and dark.

## [1.14.2](https://github.com/betoxf/Usagebar/releases/tag/v1.14.2) — 2026-11-14

- Never sign you out of Claude Code or Codex. Usagebar used to refresh their sign-ins with their own refresh tokens and keep the new ones to itself, which left the CLI holding a token that no longer worked. Now it only reads what Claude Code and Codex saved. When a sign-in has expired, the card keeps your last reading and says to open Claude Code or Codex, and picks up the renewed sign-in on its own.

## [1.14.1](https://github.com/betoxf/Usagebar/releases/tag/v1.14.1) — 2026-11-14

- Keep showing Claude while you're in the Claude app when a Codex helper, such as Codex's computer-use service, turns active in the background. Helpers without a Dock icon no longer move the menu bar.
- Rename **Connect More Tools…** to **Connections…**. It's always in the menu and opens the window with every tool. Click **Connected** on a row to disconnect it.
- Remove the separate **Sign Out** and **Forget Saved** menu items; **Disconnect** in Connections replaces them. Disconnecting forgets what Usagebar saved for that tool, and leaves a CLI's own sign-in alone.

## [1.14.0](https://github.com/betoxf/Usagebar/releases/tag/v1.14.0) — 2026-11-12

- Add Qwen for the QwenCloud Token Plan. **Sign In** on the Qwen row opens a QwenCloud sign-in inside Usagebar, and the menu bar and panel show the 5-hour and weekly (or monthly) windows with their resets. Claude Code pointed at the Qwen gateway, and the `qwen` CLI, select Qwen in focus following.
- Keep showing Claude while you're in the Claude app when the ChatGPT or Codex app turns active in the background without a window.
- Spin the panel's refresh arrow in place instead of jumping to the top of the panel and flickering.

## [1.13.0](https://github.com/betoxf/Usagebar/releases/tag/v1.13.0) — 2026-11-01

- Add DeepSeek, with its official logo. It's prepaid, so the menu bar and panel show the amount you have left, and the card lists granted credits beside it. Usagebar finds a DeepSeek Harness sign-in on its own, or uses an API key.
- Add API keys right in the setup window. **Add Key** on the z.ai and DeepSeek rows opens the row with a field, **Paste**, and **Save**, and the key is encrypted on your Mac. **Forget Saved z.ai Key** and **Forget Saved DeepSeek Key** remove it. z.ai no longer sends you to edit a config file.
- Say so when z.ai or DeepSeek rejects a key, with a link to replace it, instead of "Session expired".

## [1.12.2](https://github.com/betoxf/Usagebar/releases/tag/v1.12.2) — 2026-10-31

- Keep Cursor's last weekly reading when its weekly usage can't be read, instead of falling back to the monthly figure, which could show a spent allowance as 0%. The card notes that the reading couldn't be refreshed, and the reading is dropped at its reset time.

## [1.12.1](https://github.com/betoxf/Usagebar/releases/tag/v1.12.1) — 2026-10-31

- Remove XAI as a separate provider. Its card could appear with an error when xAI's billing service was down, even when Grok runs on the Cursor plan. Grok usage stays on the Cursor card, and Grok apps and the Grok CLI show Cursor in the menu bar. Usagebar no longer contacts xAI or reads Grok's sign-in.

## [1.12.0](https://github.com/betoxf/Usagebar/releases/tag/v1.12.0) — 2026-10-31

- Set up in one window. If Usagebar finds no sign-in on first launch, the window opens by itself. Click **Sign In** next to each tool you use, and it shows **Connected** on its own, with no Refresh. The old window that asked for a session cookie from DevTools is gone.
- Show the Usagebar logo above **Setup** in the menu bar until something is connected, and add **Connect More Tools…** under the panel's **⋯** button.
- Show Claude's plan on its card, such as Pro, Max, or Ultra, instead of how you signed in. Codex reads Pro Lite instead of Prolite, z.ai shows its plan when it reports one, and XAI no longer shows an email address where the plan goes.
- Use Kimi Code's official logo, color, and name.

## [1.11.3](https://github.com/betoxf/Usagebar/releases/tag/v1.11.3) — 2026-10-31

- Hide Claude's five-hour limit on plans that no longer have one. The menu bar and panel show the weekly limit alone instead of a 5h reading of 0%, and plans that still have the five-hour limit look the same as before.

## [1.11.2](https://github.com/betoxf/Usagebar/releases/tag/v1.11.2) — 2026-10-29

- Find Cursor again after Cursor 3.28 started encrypting its sign-in on disk. Usagebar now falls back to the Cursor Agent CLI's sign-in, so the Cursor card and its xAI, Grok, Cursor and Grok Bot marks are back, and Grok Bot in front selects them again.
- Show Grok once: when Grok is on unified billing with Cursor, the Cursor card stands for both instead of a second XAI card with the same usage.
- Show the Claude spark and the Codex logo in the menu bar, the same marks as the panel.

## [1.11.1](https://github.com/betoxf/Usagebar/releases/tag/v1.11.1) — 2026-10-25

- Show the Usagebar icon beside the title of the usage panel.

## [1.11.0](https://github.com/betoxf/Usagebar/releases/tag/v1.11.0) — 2026-10-25

- Open a usage panel from the menu bar instead of a menu: one card per provider with its mark, plan, usage meters and reset times, the same design as Usagebar for Windows. Click a card to show that provider in the menu bar.
- Display, Launch at Login, sign-out and update settings moved to the panel's ⋯ button. An available update shows in the panel's footer.

## [1.10.7](https://github.com/betoxf/Usagebar/releases/tag/v1.10.7) — 2026-10-25

- Show each provider's mark in the menu's section headers, at full contrast instead of dimmed: the Claude spark, the Codex logo, Cursor's four plan marks, and ZCode's Z mark with "Code".

## [1.10.6](https://github.com/betoxf/Usagebar/releases/tag/v1.10.6) — 2026-10-25

- Show ZCode's Z mark followed by "Code" for z.ai in the menu bar, in black or white to match the menu bar, in place of the pink "Z" and "z.ai".

## [1.10.5](https://github.com/betoxf/Usagebar/releases/tag/v1.10.5) — 2026-10-25

- Show Cursor's percentage in its black brand color, white on dark menu bars, when usage reaches 90%. It was teal.

## [1.10.4](https://github.com/betoxf/Usagebar/releases/tag/v1.10.4) — 2026-10-25

- Show the marks of everything Cursor's plan covers (xAI, Grok, Cursor and Grok Bot) above the Cursor percentage in the menu bar, in place of the cube and the "Cursor" name. They are drawn as vectors, so they stay sharp on every display.

## [1.10.3](https://github.com/betoxf/Usagebar/releases/tag/v1.10.3) — 2026-10-15

- Show Cursor's weekly allowance, the figure Cursor and Grok Bot display, with a `W` label and its weekly reset. Plans without one keep the monthly reading.

## [1.10.2](https://github.com/betoxf/Usagebar/releases/tag/v1.10.2) — 2026-10-15

- Show Cursor usage while Grok Bot is in front. Grok Bot is Cursor's agent app and draws on the same subscription; when it is signed in to the same account the menu calls the section "Cursor & Grok Bot".

## [1.10.1](https://github.com/betoxf/Usagebar/releases/tag/v1.10.1) — 2026-10-09

- Read the z.ai Keychain key through the system `security` tool instead of in the app. An update no longer brings up a password dialog for it, and a dialog that is left unanswered no longer holds up the other providers.

## [1.10.0](https://github.com/betoxf/Usagebar/releases/tag/v1.10.0) — 2026-10-08

### Focus following

- Keep the last AI tool's provider on screen when another app comes to the front. The bar no longer jumps to the provider you last clicked, so z.ai appears only after you use ZCode or a z.ai CLI.
- Follow AI CLIs in any terminal: Claude Code, Codex, Cursor Agent, Kimi, and Grok. Claude Code pointed at the z.ai or Kimi gateway shows that provider. No new permission is needed.

### Performance

- Close provider connections after each refresh. Idle HTTP/2 and HTTP/3 connections kept waking the app between refreshes.
- Stop writing cookies and cached responses to disk.
- Refresh enabled providers that are not on screen five times less often, and immediately when they are shown or the menu opens.
- Look for new sign-ins at that slower pace. **Refresh** still checks at once.

## [1.9.0](https://github.com/betoxf/Usagebar/releases/tag/v1.9.0) — 2026-10-02

### Performance

- Move credential discovery and parsing off the UI thread; cache provider availability and skip unchanged credential writes.
- Reuse unchanged status images and build menus when opened.
- Stop login timers and pending credential extraction when the login view closes.
- Poll only enabled providers, retaining an authenticated fallback if all display switches are off.

### Refresh behavior

- Use a two-minute cadence normally and at least five minutes in Low Power Mode. Pause automatic provider rotation in Low Power Mode.
- Suspend usage requests and rotation during display/system sleep; fetch stale readings on wake.
- Back off repeated failures per provider and honor server retry deadlines. Keep the last successful reading after errors.
- Add **Last Updates** to show provider freshness and retry delays.

### Compatibility

- Include ZCode in Follow Active App, selecting z.ai usage when ZCode is active.
- Package both Apple silicon and Intel architectures for macOS 14+.
- Add scheduling, cancellation, timer, menu, and rendering regression checks to CI.

## [1.8.1](https://github.com/betoxf/Usagebar/releases/tag/v1.8.1) — 2026-07-30

- Show `7d` for Codex's weekly window in the open menu, retaining `W` in the compact menu bar.
- Keep duration-driven five-hour support ready when the provider returns that window.
- Update Homebrew checksums to match the published artifact.

## [1.8.0](https://github.com/betoxf/Usagebar/releases/tag/v1.8.0) — 2026-07-20

- Add XAI/Grok Build usage and local credential discovery.
- Restore z.ai credential discovery from the macOS Keychain and configuration files.

See [earlier releases](https://github.com/betoxf/Usagebar/releases) for older changes.
