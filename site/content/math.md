---
title: Math
section: Guide
order: 6
---

Formulas are written in TeX between dollar signs, as on GitHub, and drawn on the page while the caret is elsewhere.

![A note with formulas inside its sentences and two formulas centred on their own lines](shots/math-page.png)

Put the caret inside a formula to edit its text. Holding ⌘ alone while the caret is in a formula block draws the formula in place; releasing ⌘ shows its text again.

![A formula being edited: its TeX between dollar signs inside a dashed frame with a Hold ⌘ to preview hint, the next formula still drawn](shots/math-editing.png)

## Inline and display

`$…$` draws a formula inside the line, at the size of the text around it:

```markdown
The area of a circle is $\pi r^2$.
```

`$$…$$` on lines of its own, or a `math` code block, draws the formula centred on the page:

````markdown
$$
\sum_{k=1}^{n} k = \frac{n(n+1)}{2}
$$

```math
e^{i\pi} + 1 = 0
```
````

## How the dollar signs are read

- An inline formula opens with a `$` followed by a character other than a space. It closes with a `$` that follows a character other than a space and has no digit right after it. Prices such as `$5 and $10` stay text.
- A backslash keeps a dollar sign as text: `\$`.
- Dollar signs inside code spans, autolinks, raw HTML and link addresses are text.
- A link always wins: a formula lies wholly inside a link's text or wholly outside the link.

## Drawing

- A display formula wider than the page is drawn smaller to fit.
- Each theme has its own math font: Latin Modern Math for Typewriter and Paper, Libertinus Math for Book, Fira Math for Sans.
- TeX the app cannot typeset shows as written. So do inline formulas in tables and display formulas inside quotes or list items.
- The file keeps the text exactly as typed.
