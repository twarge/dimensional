# License texts the crates do not ship

`Scripts/make-notices.py` reads each linked crate's license from the files the
crate itself ships (`LICENSE*`, `COPYING*`, `UNLICENSE`, `NOTICE*`). This
one ships none, so the text is the one its repository holds, kept here
under the repository's name (the last part of the crate's `repository` URL):

| File | Crates | From |
|---|---|---|
| `calcium.txt` | calcium-core | https://github.com/twarge/calcium, `LICENSE` |

It was taken from the repository's default branch on 21 December 2026, word
for word.

When a new dependency ships no license, the script stops and names it: add
its repository's license here the same way, and a row above.
