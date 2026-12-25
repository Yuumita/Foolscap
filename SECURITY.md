# Security

Foolscap doesn't use the network. It reads and writes:

- your library, by default `~/Movies/Foolscap Library`
- exported clips and PDFs, where you put them
- its settings, and your symbols in `~/Library/Application Support/Foolscap`

The likeliest way to attack it is a file made on purpose: a `.foolscap` or `.sketchpad` file, or a picture or PDF added
to a sketch. Whatever is in a file, opening it must not crash the app or touch anything else. `DamagedFileTests` checks this.

## If you find a hole

Please don't open a public issue. Use **Report a vulnerability** under the repository's Security tab. Say what you did,
what happened, and attach the file if there is one. Only the latest version gets fixes.

## What is in your files

A video file remembers the full path of its export folder, which contains your macOS user name. Sketches don't. Keep that in
mind before you publish one.
