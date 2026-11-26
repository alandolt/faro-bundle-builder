# faro-bundle-builder

Builds a portable offline bundle of [faro](https://github.com/alandolt/faro) for a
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
a lab package, one commit each, without history (~4 MB, plus ~22 MB MinGit).
Double-click `make-update.bat`: it asks for everything (Enter = default; the
last choices are the defaults next time):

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

Python packages and models are not touched by an update.

## Layout

- `build-bundle.ps1`: the builder; `build-bundle.bat` starts it
- `make-update.ps1`: offline update `.exe`; `make-update.bat` starts it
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
