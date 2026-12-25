# Security

Please report vulnerabilities privately with **Report a vulnerability** under the repository's Security tab, not in a public issue. Say what you did and what happened, and attach the file if there is one. Only the latest version gets fixes.

## What the app accesses

It doesn't use the network. It reads and writes:

- your library, by default `~/Movies/Foolscap Library`, and folders you add as workspaces
- exported clips and PDFs
- its settings, and your symbols in `~/Library/Application Support/Foolscap`

The most likely attack is a malicious `.foolscap` or `.sketchpad` file, picture or PDF. `DamagedFileTests` checks that damaged project files can't crash the app.

Video files contain the full path of their export folder, including your macOS user name.
