# private/

Everything in this folder except this README is gitignored. Put your own material here:

- `private/medical/` for lab reports, scan PDFs (DEXA, InBody), MRI reports, physio notes
- `private/catalog/` for your own copy of the catalog (start from `src/fitness_trainer/catalog/`)
- `private/notes/` for anything else personal

Build the apps from your own catalog with:

    make export CATALOG=private/catalog

Before every commit, run `git status` and check that nothing from here is staged.
