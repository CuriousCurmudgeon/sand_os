# Licensing

What we found reading the licences on 2026-12-29. Not legal advice.

## This repository

Apache-2.0 ([LICENSE](../LICENSE)), like PebbleOS and, by our choice of its two
licences, AtomVM. [NOTICE](../NOTICE) lists what is adapted from others. TLSF,
in `firmware/third_party/tlsf`, is BSD-3-Clause.

It holds no fonts, vendor code or built firmware: the build takes those from
PebbleOS, a submodule, and its own. The screenshots show text drawn in
PebbleOS's fonts.

## Built firmware

A built image or bundle contains more than this repository. **Don't publish
one yet**, because of the fonts.

| Part | Licence | To distribute it |
|---|---|---|
| PebbleOS, AtomVM and other open-source parts | Apache-2.0, BSD and others | Include their licences and notices; `pbl build sbom` lists PebbleOS's |
| **Fonts:** Gothic, Bitham, Leco | **Unclear** | See below |
| **Emoji** (PebbleOS's), and the letters made from Fira Sans Condensed and Noto Sans SC | SIL Open Font License 1.1; part of the emoji Apache-2.0 | Allowed; include the licences and notices: `EMOJI.LICENSE.txt` and `EMOJI.NOTO.OFL.txt` next to the emoji, `OFL.txt` in moddable's `licenses` (Fira) and next to the Noto file |
| Nordic fuel gauge library and battery model | Nordic 5-clause | Allowed, with its notice; only for use with a Nordic chip (the watch's nPM1300) |
| CST816 touch controller firmware | Hynitron, 5-clause | Allowed, with its notice; only for use with its chip |
| Bluetooth core patch | SiFli; its header says Apache-2.0, the directory's licence is 5-clause | Allowed by either; include the notice, only for use with a SiFli chip |

The three vendor licences also forbid reverse engineering the parts delivered
as binaries. They waive the notice for updates to a product with the chip in
it; including it anyway is simpler than relying on that.

### The fonts

- Google's release of Pebble's source left out "all of the system fonts", for
  licensing reasons ([README](https://github.com/google/pebble)).
- PebbleOS added them back in its commit `1a7d6575c`, "extracted from public
  QEMU images". They sit in its Apache-2.0 tree with no licence of their own.

So nothing shows that whoever owns them allowed it. Before publishing a build,
one of:

1. Replace them with fonts under an open licence, converted to PBF. This needs
   nobody's answer. `tools/make-text-fonts.py` already does it for the letters
   Gothic lacks.
2. Get a clear answer from Core Devices that they may be redistributed.

The fonts are in a bundle twice: 13 of them in our firmware, and 34, Agency FB
and emoji too, in `system_resources.pbpack`. That is stock's resource pack; we
don't use it, but the recovery firmware demands one. Replacing the fonts means
shipping a pack without them as well. Whether recovery takes a minimal pack is
not tried, nor have the pack's images been checked.

## Names

Pebble and PebbleOS are other people's names. We use them to say what this
runs on; the README says it is unofficial.
