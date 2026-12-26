# goluwa-assets

Content for [goluwa3](https://github.com/CapsAdmin/goluwa3), laid out as an addon: `fonts/`, `textures/`, `models/` and so on are at the paths the engine asks for.

There are two ways to use it, and code does not notice which one it is:

- **Without doing anything.** The engine downloads a file the first time it is needed, from the commit that is written in `goluwa/asset_repository.lua`, and checks it against the hash git has for it.
- **As a checkout.** `git clone https://github.com/CapsAdmin/goluwa-assets addons/goluwa-assets --branch main --single-branch` in the folder of the engine. Its files are used as they are, also without a network, and changes to them show up right away.

To release a change: commit and push here, then write the new commit in `goluwa/asset_repository.lua`.

Files over 100 MB and Git LFS do not work, the raw links of GitHub do not serve them.

The `master` branch is the content of older versions of the engine.
