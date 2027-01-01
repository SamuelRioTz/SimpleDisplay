# Website sources

The pages in `website/` are generated. Edit the templates here and the texts in
`website/l10n/{en,es,de}.json`, then run:

```bash
python3 scripts/build-website.py
python3 scripts/test_website.py
```

Commit the sources together with the generated files.
