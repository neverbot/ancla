---
title: Diagrams
section: Guide
order: 7
---

A code block marked `mermaid` is drawn as a diagram on the page.

![A note with a flowchart of five boxes joined by arrows, drawn between two paragraphs](shots/diagrams-page.png)

Put the caret inside the block to edit its text; move it out and the drawing comes back. The file keeps the text exactly as you typed it. Holding ⌘ alone while the caret is in the block draws the diagram in place; releasing ⌘ shows its text again.

![A diagram being edited: its mermaid code block inside a dashed frame with a Hold ⌘ to preview hint](shots/diagrams-editing.png)

````markdown
```mermaid
flowchart LR
  Write --> Save --> Push
```
````

With the caret elsewhere, the same block shows as:

```mermaid
flowchart LR
  Write --> Save --> Push
```

A diagram wider than the page is drawn smaller to fit.

## Kinds of diagram

Flowcharts, sequence, class, state and entity relationship diagrams, pie charts, gantt charts, git graphs, mind maps, timelines, journeys and quadrant charts.

## When a block stays as text

A block that cannot be drawn shows as written, with one muted line under it saying why. Nothing in the file changes.

| Case | What you see |
|---|---|
| A typing mistake in the type | "Unknown diagram type", with a suggestion such as "Did you mean flowchart?" |
| A mistake in the lines after it | "This diagram cannot be read; check its syntax." |
| Over 20,000 characters | "This diagram is too long to draw." |
| Over 500 connections | "This diagram has too many connections to draw." |
| An empty block | "This diagram has nothing to draw." |
| A drawing 4,000 points or more across | "This diagram is too large to draw." |

A `mermaid` block inside a quote or a list item shows as code.

## Colours

Diagrams take the tones of the current theme, by day and by night: labels and lines in the ink colour, fills in lighter tones of it, labels in IBM Plex Mono. Lines such as `style`, `classDef` and `linkStyle` are kept in the file but do not colour the drawing.

> **Note.** Gantt charts mark critical tasks in red, and journeys colour their scores from red to green.
