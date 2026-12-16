# First commit

From the repo root, after copying all files in:

```bash
git init
git add .
git status          # check: no tools/, builds/, game/.godot/ listed
git commit -m "Initial setup: data tools, Godot test scene, touch controls, exe/apk export"
git branch -M main
git remote add origin https://github.com/<your-user>/pokemon-definitive.git
git push -u origin main
```

Make the GitHub repo **private** before the push. To hide it later: Settings > General > Change visibility.

## Checklist before pushing

- [ ] Ran `python scripts/setup.py` at least once (or skipped on purpose)
- [ ] Ran the game once in Godot (F5) and it opens
- [ ] No `.keystore`, `.jks` or `.env` files in the commit
- [ ] Repo is private
