# Screenshots

The page shows every screenshot in a light and a dark variant and switches them with the
theme (system setting or the Auto / Light / Dark toggle in the header). If a file is missing,
the page draws a placeholder window labelled with the missing file name, so you can drop
files in here one by one; no HTML changes needed.

## Required files

| Slot        | Light                   | Dark                   | Content                                                  |
|-------------|-------------------------|------------------------|----------------------------------------------------------|
| `main`      | `main-light.png`        | `main-dark.png`        | Hero: main window, project list in folders, a project selected, service status visible at the bottom of the sidebar |
| `project`   | `project-light.png`     | `project-dark.png`     | Project detail: domains, document root, PHP version & settings, database |
| `wordpress` | `wordpress-light.png`   | `wordpress-dark.png`   | WordPress: `.wpress` import sheet (or a WordPress / Multisite project) |
| `setup`     | `setup-light.png`       | `setup-dark.png`       | Setup sheet: components (Homebrew, Caddy, Apache, Mailpit …), general settings, updates |

Current state: all eight screenshots (light and dark) are real screenshots (English UI,
2720 × 1660 px, demo projects `client.test`, `shop.test`, `blog.test`).
`hafen-app.png` is the old German placeholder; keep it.

## How to take them

- **Same window size for light and dark**, and the same size for all slots: about
  **1360 × 830 pt**. The page reserves that 1360:830 aspect ratio.
- **Retina (2×)**: export at **2720 × 1660 px**. PNG.
- **English UI**: set Hafen's language to English (System Settings → General → Language & Region →
  Apps → Hafen → English).
- Window only, no desktop: `⌘⇧4`, then `Space`, then click the window. Hold `⌥` while clicking to
  leave out the window shadow (recommended: the page draws its own frame).
- Use believable demo data (e.g. `client.test`, `shop.test`), no real client names.
- Optional: compress with `pngquant` or ImageOptim before publishing.
