# Gaabe Institute design system

## Brand distribution

The platform uses **Teal Ocean** for ordinary application identity and
**Midnight Emerald** only for premium, completed, achievement, and positive
academic states. Functional danger, warning, and information colours remain
semantic rather than being forced into the brand ratio.

## Semantic tokens

| Purpose | Light | Dark |
| --- | --- | --- |
| Application background | `#F5FBFA` | `#041C20` |
| Surface | `#FFFFFF` | `#062C30` |
| Secondary surface | `#D9FAF6` | `#0B3539` |
| Primary text | `#062C30` | `#D9FAF6` |
| Secondary text | `#48696B` | `#A3C9C7` |
| Primary action | `#0B6B6E` | `#2ED4C7` |
| Focus | `#0B6B6E` | `#82ECE4` |
| Premium/success | `#2E7D5B` | `#5EBE97` |

The source of truth is `packages/ui/src/styles.css`. Apps and components must
use semantic variables (`--primary`, `--surface`, `--text`, `--accent`, etc.)
instead of adding hard-coded brand values.

## Portal treatments

- Student portal uses low-opacity, restrained frosted surfaces to support long
  reading and worksheet sessions. It is not a heavy glassmorphism interface.
- Admin portal uses solid, information-dense teal surfaces with only restrained
  translucency in navigation/elevation layers.
- Uploaded documents retain their original appearance. The viewer chrome adapts
  to the theme, not the document bytes.

## Theme behavior

Light, dark, and system are available in the shared header control. Preference
is saved locally as `gaabe.theme`; system preference follows browser media
changes. A short pre-render script applies a saved manual preference before
React mounts, preventing a flash of the opposite theme.

## Typography and direction

English uses Inter. Dhivehi uses locally hosted Faruma with Noto Sans Thaana
fallback, 18–20px responsive body scale, and expanded line height. CSS logical
properties and directional active indicators support English LTR and Dhivehi
RTL without separate low-quality layouts.
