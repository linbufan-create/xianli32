# Xianli-32 website

Run from the repository root with Python 3.10 or newer. The static generator uses only the standard library. No package install, CDN or API key is required.

```sh
python website/build.py
python website/check.py
python -m http.server 8000 --bind 127.0.0.1 --directory build/obj_website
```

Open [the local project URL](http://127.0.0.1:8000/xianli32/). Rebuild after editing. Serve the parent directory so that paths match the project site.

- Edit [the page fragments](pages/) and [the shared layout](layout.html). Python string templates use `$architecture`, `$docs` and other values in [build.py](build.py). Escape literal dollar signs as `$$`.
- The mark and processor illustration are original vectors. [chip.py](chip.py) draws a conceptual package, not a board pinout. The build copies only named assets. The checker rejects unexpected files in the publishing directory.
- Check all navigation routes at mobile and desktop widths, keyboard focus, image rendering and reduced motion. The source checker validates local links and document paths against the checkout. It does not test external service availability.
- [The workflow](../.github/workflows/deploy-pages.yml) checks pull requests targeting main. Only pushes to main and manual runs on main can publish. Select GitHub Actions as the Pages source and allow main in the github-pages environment. After the first successful deployment check the project URL, direct subpage loads and HTTPS.

[Contribution guide](../CONTRIBUTING.md)
