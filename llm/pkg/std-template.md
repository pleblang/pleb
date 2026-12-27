# `std/template`

Logic-less HTML and text template renderer ({{ key }}, {{{ raw }}}, {{#if key}}...{{/if}}).

Verified laws (Lean 4.34.0 replayed): **4**

## Types
- `choice TagKind` (L7): Classification of a template substitution directive.

## Functions
- `func outputs_value(k: TagKind) bool` — Pure helper: returns true when a tag kind produces output from a context variable.
- `func auto_escapes(k: TagKind) bool` — Pure helper: returns true when a tag kind auto-escapes HTML output.
- `func is_truthy(val: str) bool` — Pure helper: truthiness check for template conditionals (non-empty and not "false"/"0").
- `func render_impl(tmpl: str, ctx: &map<str, str>, html_mode: bool) (str, err)`
- `func all_true(flags: &list<bool>) bool`
- `func render_html(tmpl: str, ctx: &map<str, str>) (str, err)` — Renders an HTML template with automatic HTML escaping on `{{ key }}` and raw output on `{{{ key }}}`.
- `func render_text(tmpl: str, ctx: &map<str, str>) (str, err)` — Renders a plain-text template without HTML escaping.

## Verified Laws
- `law auto_escape_only_escaped_tag` (L111)
- `law auto_escape_implies_outputs_value` (L119)
- `law truthy_standard_values` (L139)
- `law control_tags_emit_no_value` (L147)
