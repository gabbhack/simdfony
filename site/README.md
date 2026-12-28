# Build the manual

From the repository root, use Python 3 and the same Markdown version as
[the Pages workflow](../.github/workflows/pages.yml).

```sh
python3 -m venv build/docs-env
build/docs-env/bin/pip install Markdown==3.10.2
build/docs-env/bin/python site/build.py
python3 -m http.server 8000 --bind 127.0.0.1 --directory build/site
```

Open [the local site](http://127.0.0.1:8000/). Edit the
[guide](../docs/guide.md) and [API reference](../docs/api.md) as Markdown.
The examples page displays the programs from [examples](../examples/).
The home page fills in the input and mask in [compress_mask.nim](../examples/compress_mask.nim)
when a reader downloads the program.

Try both messages, move the digits, then toggle an individual byte.
Download the program into a project with Simdfony and run
`nimony c -r compress_mask.nim`. Its output should match the diagram.

Pull requests build a Pages artifact. Pushes to `main` publish the built
manual to [GitHub Pages](https://gabbhack.github.io/simdfony/).
