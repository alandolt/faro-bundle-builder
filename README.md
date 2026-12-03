# faro-bundle-builder

Builds a portable offline bundle of [faro](https://github.com/pertzlab/faro) for a
microscope PC (Windows 10/11 x64): Python 3.12, faro and a lab package
(faro-aoki, faro-pertzlab or another git URL) as editable git clones, a choice
of napari plugins, the cellpose / convpaint models and the GUI icons. It can
also pack the bundle as one self-extracting `.exe` (7-Zip).

The bundle has no venv: everything is installed into its own `python\`, so the
folder can be moved to any path or drive.

## Use

Double-click `build-bundle.bat`, or:

```bat
powershell -ExecutionPolicy Bypass -File build-bundle.ps1 -Lab aoki -Yes
```

Needs uv and git on PATH; 7-Zip for the `.exe`. The parameters are listed at
the top of `build-bundle.ps1`. Run it again on an existing bundle to update it
(the last choices are saved in `bundle-config.json` and are the defaults).

## Updates for a PC without internet

`make-update.ps1` builds one self-extracting `.exe` with the code of faro and
a lab package, one commit each, without history (~4 MB, plus ~22 MB MinGit),
or a full update (below). Double-click `make-update.bat`: it asks for
everything (Enter = default; the last choices are the defaults next time):

- code or full update
- where the code comes from: GitHub (a branch, tag or commit of faro and of
  the lab package; default `main`) or a local bundle folder (the commits
  checked out in its clones; uncommitted changes are not shipped)
- the lab package (faro-aoki, faro-pertzlab, another git URL)
- the bundle folder on the PC, shown as default in the window (default
  `C:\<lab repo>`, e.g. `C:\faro-aoki`; the window checks it and can browse)
- MinGit included (needed for the first update of a PC) or left out
- the output folder (default Documents): `faro-update-<lab>-<date>.exe`

Without questions:

```bat
powershell -ExecutionPolicy Bypass -File make-update.ps1 -Lab aoki -Yes
powershell -ExecutionPolicy Bypass -File make-update.ps1 -Lab aoki -LabRef f44da9b -FaroRef main -NoGit -Yes
powershell -ExecutionPolicy Bypass -File make-update.ps1 -Bundle faro-aoki-offline-cpu -Target D:\faro -Yes
```

The GitHub clones (only the needed commit) and MinGit are kept in `cache\`.

On the PC: close napari, double-click the `.exe`, check the folder, Update.
No admin rights, no internet. The PC can be at any older version. The updater
(`updater\update.ps1`) keeps local work:

- new own files stay; one with the name of a new file of the update is renamed
  to `<name>.local-<date>.<ext>`
- changes to existing files are merged with the update line by line (e.g. a
  config group added by the update and presets changed on the PC); where both
  added lines at the same place (e.g. each a new config group), both are kept;
  where both changed the same lines, the update wins
- if anything fails in a repository, it is put back as it was
- a notebook (`.ipynb`) changed locally and by the update is not merged: the
  update's version keeps the name, the local one becomes `.local-<date>.ipynb`
- changed files are copied to `update-backups\<date>\` first;
  `update-backups\<date>\undo.bat` undoes the update

Models are not touched by a code update, and Python packages only as below.
At the end of every update git packs the repositories (`git gc`).

### Git packages in a code update (wheels)

A code update can also bring the packages the bundles install from git: the
pertzlab build of `pymmcore-widgets` (branch `pertzlab`) and `napari-tiff`
(alandolt fork, `main`). The menu asks which ones (default: none). Without
questions: `-Packages pymmcore-widgets`, `-Packages "pymmcore-widgets@<branch,
tag or commit>,napari-tiff"`, or `-Packages none`. From GitHub, each one asks
for a branch, tag or commit. From a local bundle, the update takes the commit
installed in that bundle. Needs uv on PATH. The clones (with their history,
because the version number comes from the git tags) are kept in
`cache\repos\pkg-*`.

Each package becomes a wheel (a few hundred KB). On the PC the updater
installs it into the bundle's Python with `pip install --no-deps --no-index`.
The other packages stay as they are:

- the installed version's files are copied to
  `update-backups\<date>\packages\` first; an error, or `undo.bat`, puts that
  version back
- a package already at that commit is left alone
- afterwards it checks that faro, the lab package and the packages import, and
  runs `pip check`

The dependencies are **not** updated. If a new version needs a newer package
(e.g. a newer `pymmcore-plus`), the import check or `pip check` shows a
warning. Then the bundle needs a full update; `undo.bat` goes back until then.

### Full update (Python, packages, code)

Choose "full" in the menu (or `-Full -Bundle <bundle>`): the `.exe` holds the
whole builder bundle as built (CPU or GPU), without its clones (the code comes
as snapshots like above) and without the big models (`-Models` includes them,
e.g. when a plugin was added). CPU bundle: ~0.7 GB.

On the PC, the bundle there is not changed until the last step:

1. the new bundle goes next to it (`<folder>.new-<date>`)
2. `faro\` and the lab package are copied from the PC's bundle and updated
   there with the rules above (own files and changes kept)
3. what only the PC's bundle has moves over: models, own folders and files
   (e.g. data), `Micro-Manager*`, `update-backups\`, `update-history.txt`;
   the microscope of `faro-napari.bat` stays
4. the new bundle checks itself (`scripts\check_bundle.py`)
5. the folders are swapped; the old bundle stays as `<folder>.old-<date>`
   until it is deleted

A change of torch / pymmcore / plugins (e.g. GPU -> CPU) is shown and must be
confirmed. An error before step 5 puts everything back and deletes the new
folder. Undo: `update-backups\<date>\undo.bat` swaps the folders back.
Windows does not start an `.exe` of 4 GB or more; `make-update` warns.

Without questions, `-Yes` uses only the parameters and the built-in defaults
(not the last answers of the menu).

### Windows 7 bundle (`C:\faro-aoki-w7`)

`make-update-w7.ps1` (double-click `make-update-w7.bat`) builds a code update
for the Windows 7 bundle, which is made by its own `build-bundle.ps1` in
`C:\faro-aoki-w7`. Code only, from GitHub (default `main` of faro and the lab
package); packages are never updated and a full update is not supported (the
new code must run with the bundle's packages). Output:
`faro-update-<lab>-w7-<date>.exe`, default target `C:\<lab repo>-w7`.

- It ships MinGit 2.46.2, the last Git for Windows that runs on Windows 7
  (fixed version, kept in `cache\win7\`).
- Same updater (`updater\update.ps1`): the manifest says `Win7`, so it accepts
  only a Windows 7 bundle (no `bundle-config.json`; `python\`,
  `env\pyproject.toml`, the clones), and a normal update refuses it. After the
  update it checks that faro and the lab package still import with the
  bundle's packages (a warning only; `undo.bat` goes back).
- The Windows 7 PC needs PowerShell 5.1: WMF 5.1 and .NET 4.6.2, installed by
  the bundle's `1_prerequisites.bat`. `update.cmd` says so when it is missing.
- Last answers: `cache\make-update-w7-last.json`.

```bat
powershell -ExecutionPolicy Bypass -File make-update-w7.ps1 -Yes
```

## Layout

- `build-bundle.ps1`: the builder; `build-bundle.bat` starts it
- `make-update.ps1`: offline update `.exe`; `make-update.bat` starts it
- `make-update-w7.ps1`: the same for the Windows 7 bundle (code only);
  `make-update-w7.bat` starts it
- `updater\`: what runs on the PC (`update.cmd` starts `update.ps1`)
- `tools\7zSD-user.sfx`: self-extractor that starts the updater (see
  `tools\README.md`; why it needs its own manifest)
- `files\`: copied into every bundle (launchers, `env.ps1`, helper scripts)
  - `scripts\check_bundle.py`: checks a finished bundle
  - `scripts\faro_bundle_env.py`: the bundle's Python finds its models and a
    `Micro-Manager*` folder itself
  - `scripts\vscode_settings.py`: VS Code uses the bundle's Python

The Windows 7 bundle (`C:\faro-aoki-w7`) is built separately, see its
`BUILD-WIN7.txt`.
