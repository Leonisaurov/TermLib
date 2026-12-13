# The indexed editor

The Editor stores text in a persistent treap of pieces with a line index:

- line lookups are `O(log n)` with bounded piece scans;
- undo is a root swap, so it never copies the document;
- multi-cursor edits are a single undo step.

This note is opened, edited and previewed by the same widget.
