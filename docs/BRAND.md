# Usagebar brand assets

The approved Usagebar identity is stored in `assets/brand`.

| Asset | Intended use |
| --- | --- |
| `usagebar-logo.png` | Repository hero, documentation, release notes, and light-background horizontal placements. |
| `usagebar-icon.png` | Transparent 1024px master for app and repository icon usage. |
| `JustaUsageBar/Assets.xcassets/AppIcon.appiconset` | Generated macOS sizes from 16px through 1024px. |
| `JustaUsageBar/Assets.xcassets/UsagebarLogo.imageset` | The symbol alone for the menu bar's Setup label, cropped from the master. It is a template image, so it follows light and dark. |

## Usage guidance

- Keep the logo on white or very light neutral backgrounds.
- Preserve the original proportions and clear space.
- Do not stretch, rotate, recolor, outline, or add provider branding.
- Use the standalone icon only when the wordmark would be unreadable.
- Regenerate every AppIcon size from the master after changing the icon.
- Inspect the 16px and 32px files after any change.

The symbol represents a compact usage window with a local loading indicator. It is provider-neutral and should not be combined with Anthropic or OpenAI trademarks.

## Provider marks

Provider logos appear only to identify a provider's usage and its setup row. Keep each one in its owner's form. The Kimi Code logo in `KimiCodeLogo.imageset` comes from kimi.com/code, and only its wordmark turns white in dark mode. The DeepSeek logo in `DeepSeekLogo.imageset` is `images/logo.svg` from the deepseek-ai/DeepSeek-LLM repository, and likewise only its wordmark turns white in dark mode. The Antigravity mark in `AntigravityMark.imageset` is the outline of the arch in Antigravity's own app icon, in one color that follows the menu bar's appearance, like the Cursor and ZCode marks.

Usagebar is not affiliated with, endorsed by, or sponsored by any of these providers. See the [README](../README.md#not-affiliated-with-any-provider).
