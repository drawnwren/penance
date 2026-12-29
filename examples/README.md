# Examples

- [`basic`](basic/) is one library with no Hackage dependencies.
- [`multi-package`](multi-package/) has a library, `model`, and a program, `server`,
  that uses it. Each has its own package and development shell.

Both use the checkout around them as their Penance input, so run them from the
repository root with an explicit override:

```sh
nix build path:./examples/basic --override-input penance path:$PWD
nix develop path:./examples/basic#simple-lib --override-input penance path:$PWD
nix build path:./examples/multi-package#server --override-input penance path:$PWD
nix develop path:./examples/multi-package#model --override-input penance path:$PWD
```

When you copy an example, replace its Penance input URL. Plain `nix build` and
`nix develop` then work in its directory.
