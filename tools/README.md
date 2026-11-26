# tools

- `7zSD-user.sfx`: the 7-Zip SFX module for installers (`bin\7zSD.sfx` of the
  [LZMA SDK](https://www.7-zip.org/sdk.html) 26.06, public domain), with an
  `asInvoker` manifest added by `set-manifest.ps1`. `make-update.ps1` puts it
  in front of the update archive: it unpacks to `%TEMP%`, runs `update.cmd` and
  deletes the folder afterwards.

  Why the manifest: the original module has none, and its version info says
  "7z Setup SFX". Windows' installer detection then asks for admin rights for
  every .exe built from it. With `asInvoker` it runs as the normal user (the
  update writes only into the bundle folder and `%TEMP%`).

  For a newer SDK: take its `bin\7zSD.sfx` and run
  `powershell -ExecutionPolicy Bypass -File set-manifest.ps1 -In <7zSD.sfx> -Out 7zSD-user.sfx`.
