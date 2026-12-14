# lispy

A Neovim port of the Lispy editing model for Clojure, ClojureScript,
ClojureCLR, and EDN, with structural editing also available in Fennel,
Scheme, and Racket buffers. It uses a small Clojure-aware syntax scanner, Conjure for
Clojure REPL evaluation, and Neovim LSP for navigation and inline help.

## Install

Add this directory to Neovim's runtime path or install it as a local plugin.
The plugin attaches automatically to `clojure`, `clojurescript`, `clojurec`,
`edn`, `fennel`, `scheme`, and `racket` buffers. Buffers opened from `*.edn`
files, such as `deps.edn`, are assigned the `edn` filetype automatically.

```lua
require("lispy").setup()
```

Install Conjure and connect it to a Clojure REPL for evaluation. Attach a
Clojure language server for definition, workspace-symbol, and documentation
features. Install [flash.nvim](https://github.com/folke/flash.nvim) for the
label-based ace navigation commands.

## Bindings

All default Lispy keybindings are **Insert-mode only**. Normal and Visual mode
are left untouched. Letter commands activate only immediately before an
opening delimiter or after a closing delimiter; elsewhere their original
characters remain typeable. The `[` / `]` navigation commands are the
position-independent exception. The `xm` macroexpand command
operates on the form under the cursor and inserts a formatted expansion as a
sibling on the next line. Unbound ASCII letters and digits are suppressed at
delimiter boundaries, where whitespace and newline remain insertable; a bound
command with no target is a no-op. To support `x`-prefixed multi-key commands,
Lispy raises Neovim's global `timeoutlen` to at least 2000 ms when mappings are
enabled. `x` is inserted immediately at ordinary positions; at delimiter
boundaries, Lispy waits for an `x`-prefixed command. `[` and `]` are reserved
for navigation at any position, and `}` inserts `[]` as the workaround for
typing those delimiters. Regions selected with `a` are one-shot: the next
Lispy shortcut may use the region, then clears it. `>` and `<` remain literal
at non-delimiter positions, even when a region is selected.

| Key | Action |
| --- | --- |
| `h` / `l` / `d` | From before an opening delimiter, `h` moves to the parent opening delimiter and `l` to after its matching close; from after a closing delimiter, `h` moves to before its matching open and `l` to after the parent close. `h` / `l` stop at the outermost list. `d` switches between the matching sides of the current collection |
| `j` / `k` | Move to the next / previous sibling list at the same nesting level; preserve the delimiter side, and do nothing when there is no sibling |
| `f` | Flow to the next opening or previous closing delimiter |
| `b` | Return to the previous structural-motion position |
| `[` / `]` | Move to the previous / next same-level form, including atoms and collections; land after atoms, before a collection opener with `[`, and after its close with `]`. At the first / last form, fall back to the enclosing list boundary ([upstream reference](https://oremacs.com/lispy/#lispy-forward)) |
| `>` / `<` | Before an opening delimiter, `>` barfs the first element to the left and `<` slurps the previous sibling; after a closing delimiter, `>` slurps the next sibling and `<` barfs the last element to the right. Changed lines are reindented with the buffer's `indentexpr`, or `shiftwidth` as a fallback. With a marked region, they grow / shrink it at the active end |
| `r` / `C` | Raise a form / convolute nested calls |
| `s` / `w` | Move a form down / up among siblings; with a marked region, move it |
| `<C-d>` / `<Del>` / `D` | Delete the current form; `D` also copies it to the same register as `y` |
| `/` / `S` | Splice a collection / stringify the current collection |
| `(` / `{` / `"` | Insert `()` or `{}` at a structural position; `"` inserts a quote pair anywhere outside a string and skips an existing closing quote inside a string |
| `}` | Insert `[]` anywhere as the workaround for the reserved `[` / `]` keys |
| `;` | Toggle Clojure reader-discard `#_` on the current form |
| `M-j` / `+` | Split a list at the cursor / join adjacent like-delimited collections |
| `i` / `O` | At a structural boundary, `i` prettifies a form or marks the car of an active region; `O` puts a form on one line. Elsewhere `i` is inserted as text |
| `xf` / `xd` | Convert `defn` to `fn` / convert `fn` to a named `defn` |
| `xm` | Insert the REPL `macroexpand-1` result as a sibling on the next line; only the outer form is multiline, with arguments aligned to the first argument |
| `xe` / `xr` | Evaluate the current form through the active REPL and replace it with the result |
| `e` / `E` | Evaluate via the active REPL / evaluate and insert the result as a sibling on the next line |
| `y` / `P` | Copy the current form to the unnamed register (and configured clipboard register) / replace the current form with the unnamed register |
| `a` | Use Flash labels to jump to the end of a symbol |
| `q` / `Q` | Use Flash labels to jump to a list / character in the current form |
| `g` | At a collection boundary, jump to the current top-level form's opener; press `g` again there to use Flash labels to choose among top-level form openers visible on screen |
| `F` | Go to current form's head definition through LSP |
| `<M-.>` / `<M-,>` | LSP definition / jump back |
| `<C-1>` / `<C-2>` | LSP hover documentation / signature help |
| `:LispyEval` / `<localleader>re` | Evaluate the form under the cursor via the active REPL |

## Port status and limitations

This implements a substantial subset, not every command in upstream Lispy:

- Region operations act on whole parsed forms; arbitrary partial-symbol
  regions, region convolutions, teleport, and all Lispy region edge cases are
  not implemented.
- `xf`/`xd` handle basic single-arity function forms; docstrings, attributes,
  multiple arities, and complex metadata need manual handling.
- `cond`/`if` and thread-last conversions cover common forms, not every macro
  expansion or unusual reader form.
- Formatting is a structural whitespace formatter, not `cljfmt`/`zprint`;
  forms with line comments are deliberately rejected.
- Definition, symbol, hover, and signature features require an attached LSP
  server. They use Neovim LSP rather than Lispy's CIDER/semantic-tag backend.
- `a`, `q`, `Q`, and the second-step `g` navigation require
  folke/flash.nvim; `g` targets top-level collection openers visible on screen.
- Emacs-specific `edebug`/ERT hooks and Emacs outline/narrowing/ediff workflows
  have no direct Neovim equivalent here and are not ported. Other Lispy
  commands outside the bindings above are also not implemented.
- The scanner handles common Clojure delimiters, strings, comments, sets,
  reader prefixes, and tagged forms, but is not a complete Clojure reader.

This project is distributed under GPL-3.0-or-later.
