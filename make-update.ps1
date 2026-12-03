# Build an update for faro bundles: one self-extracting .exe for the microscope
# PC (no internet needed there).
#
#   double-click make-update.bat            asks for everything (Enter = default)
#   or: powershell -ExecutionPolicy Bypass -File make-update.ps1 -Lab aoki -Yes
#
# Full update (-Full): also Python and all packages, i.e. the whole builder
# bundle -Bundle (CPU or GPU as it was built), without the big models (they
# stay on the PC; -Models includes them). 1-3 GB. On the PC the new bundle is
# put next to the old one, local work is taken over, then the folders are
# swapped (the old one is kept; undo.bat swaps back). See updater\update.ps1.
#
# Code update (default): the code of faro and of a lab package (faro-aoki, ...),
# one commit each, without history (faro ~4 MB). Taken from
#   - GitHub (default): a branch, tag or commit of each repository
#     (-Lab aoki|pertzlab|<git URL>, -FaroRef, -LabRef; default main), or
#   - a local bundle folder (-Bundle): the commits checked out in its clones
#     (uncommitted changes are not shipped).
# The PC can be at any older version.
#
# A code update can also bring packages that the bundles install from git
# (-Packages: pymmcore-widgets pertzlab build, napari-tiff): built here as
# wheels, installed on the PC into the bundle's Python with pip --no-deps (the
# other packages stay; undo.bat puts the old version back). From GitHub: a
# branch, tag or commit each (-Packages pymmcore-widgets@<ref>); from a local
# bundle: the commit installed in it. Needs uv on PATH.
#
# On the PC: double-click the .exe, check the folder (default -Target, can be
# changed in the window), Update. Own files and changes are kept, see
# updater\update.ps1. Undo: update-backups\<date>\undo.bat in the bundle.
#
# The .exe also contains MinGit (git for the update, installed in the bundle's
# bin\git; ~22 MB): needed for the first update of a PC. -NoGit leaves it out.
#
# The last choices are the defaults of the questions next time
# (cache\make-update-last.json); -Yes ignores them (parameters + built-in defaults).
# Needs: git on PATH, 7-Zip; internet for GitHub and the MinGit download
# (both kept in cache\).
param(
    [switch]$Full,                              # full update: Python, all packages and the code of -Bundle
    [switch]$Models,                            # full update: with the models (default: taken from the PC)
    [string]$Lab = "",                          # aoki | pertzlab | <git URL of another lab package>
    [string]$FaroRef = "",                      # branch, tag or commit of faro (default main)
    [string]$LabRef = "",                       # branch, tag or commit of the lab package (default main)
    [string]$Bundle = "",                       # instead of GitHub: the commits of this local bundle
    [string]$Packages = "",                     # code update: git packages as wheels, e.g. "pymmcore-widgets,napari-tiff@main"; "none"
    [string]$Target = "",                       # bundle folder on the PC (default C:\<lab repo>, e.g. C:\faro-aoki)
    [string]$Name = "",                         # in the file name (default: the lab, e.g. aoki)
    [string]$Out = "",                          # output folder (default: Documents)
    [switch]$NoGit,                             # without MinGit
    [string]$GitZip = "",                       # this MinGit zip instead of the newest
    [string]$FaroUrl = "https://github.com/pertzlab/faro.git",
    [switch]$Yes                                # no questions: parameters + built-in defaults
)
trap {
    Write-Host "`nERROR: $_" -ForegroundColor Red
    if (-not $env:FARO_BUILD_BAT -and -not $Yes) { Read-Host "Press Enter to close" | Out-Null }
    exit 1
}
function Check([string]$what) { if ($LASTEXITCODE) { throw "$what failed (exit code $LASTEXITCODE)" } }
$NoBom = New-Object Text.UTF8Encoding $false
[Console]::OutputEncoding = $NoBom          # git's output (commit subjects) as UTF-8
$Date = Get-Date -Format "yyyy-MM-dd"
$Cache = "$PSScriptRoot\cache"
$LastFile = "$Cache\make-update-last.json"

$Labs = [ordered]@{
    aoki     = @{ Url = "https://github.com/alandolt/faro-aoki.git";    Label = "faro-aoki      Aoki lab" }
    pertzlab = @{ Url = "https://github.com/pertzlab/faro-pertzlab.git"; Label = "faro-pertzlab  Pertz lab" }
}
# Packages the bundles install from git (build-bundle.ps1): a code update can
# bring them as wheels. Ref: the default branch; Module: for the import check.
$GitPkgs = [ordered]@{
    "pymmcore-widgets" = @{ Url = "https://github.com/pertzlab/pymmcore-widgets.git"; Ref = "pertzlab"; Module = "pymmcore_widgets"
                            Label = "pymmcore-widgets  pertzlab build (stage map, continuous focus)" }
    "napari-tiff"      = @{ Url = "https://github.com/alandolt/napari-tiff.git"; Ref = "main"; Module = "napari_tiff"
                            Label = "napari-tiff       alandolt fork" }
}

# ---------------------------------------------------------------- prompts
function Ask([string]$prompt, [string]$default) {
    if ($Yes) { return $default }
    $a = Read-Host "$prompt [$default]"
    if ([string]::IsNullOrWhiteSpace($a)) { return $default } else { return $a.Trim() }
}
function AskChoice([string]$title, [string[]]$keys, [string[]]$labels, [string]$default) {
    if ($Yes) { return $default }
    Write-Host "`n$title"
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $mark = if ($keys[$i] -eq $default) { "*" } else { " " }
        Write-Host ("  {0}{1}) {2}" -f $mark, ($i + 1), $labels[$i])
    }
    while ($true) {
        $a = Read-Host "Number (Enter = *)"
        if ([string]::IsNullOrWhiteSpace($a)) { return $default }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) { return $keys[$n - 1] }
    }
}
# Several choices: returns the chosen keys (none: an empty list)
function AskMulti([string]$title, [string[]]$keys, [string[]]$labels, [string[]]$default) {
    if ($Yes) { return ,@($default) }
    Write-Host "`n$title"
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $mark = if ($default -contains $keys[$i]) { "*" } else { " " }
        Write-Host ("  {0}{1}) {2}" -f $mark, ($i + 1), $labels[$i])
    }
    while ($true) {
        $a = Read-Host "Numbers, e.g. 1,2; 0 = none (Enter = *)"
        if ([string]::IsNullOrWhiteSpace($a)) { return ,@($default) }
        if ($a.Trim() -eq "0") { return ,@() }
        $sel = @(); $ok = $true
        foreach ($t in @($a -split '[,\s]+' | Where-Object { $_ })) {
            $n = 0
            if ([int]::TryParse($t, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) { $sel += $keys[$n - 1] } else { $ok = $false }
        }
        if ($ok) { return ,@($sel | Select-Object -Unique) }
    }
}
function Get-LabDir([string]$url) { ($url.TrimEnd('/') -split '[/:]')[-1] -replace '\.git$', '' }

# ---------------------------------------------------------------- tools
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw "git not found on PATH" }
$sevenZip = @((Get-Command 7z -ErrorAction SilentlyContinue).Source,
              "$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") |
    Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $sevenZip) { throw "7-Zip not found (https://www.7-zip.org)" }
$sfx = "$PSScriptRoot\tools\7zSD-user.sfx"
if (-not (Test-Path $sfx)) { throw "$sfx missing (see tools\README.md)" }
New-Item -ItemType Directory -Force $Cache | Out-Null
# The last choices are the defaults of the questions. Not with -Yes: then
# only the parameters and the built-in defaults count (a script gets the same
# update every time, e.g. never a full one or one without git by accident).
$last = $null
if (-not $Yes -and (Test-Path $LastFile)) { try { $last = Get-Content $LastFile -Raw | ConvertFrom-Json } catch { } }

# ---------------------------------------------------------------- 1. kind, where the code comes from
if (-not $PSBoundParameters.ContainsKey("Full") -and -not $Lab) {
    $def = if ($last -and $last.Kind) { $last.Kind } else { "code" }
    $Full = (AskChoice "Kind of update:" @("code", "full") `
        @("code: faro + the lab package (a few MB)",
          "full: Python, all packages (CPU / GPU) and the code, from a bundle built here (1-3 GB)") $def) -eq "full"
}
$Source = if ($Full -or $Bundle) { "bundle" } elseif ($Lab) { "github" } else {
    $def = if ($last -and $last.Source) { $last.Source } else { "github" }
    AskChoice "Code to ship:" @("github", "bundle") `
        @("from GitHub: faro + a lab package, a branch / tag / commit of each",
          "from a local bundle folder: the commits checked out in its clones") $def
}

if ($Source -eq "bundle") {
    if (-not $Bundle) {
        $found = @(Get-ChildItem $PSScriptRoot -Directory | Where-Object { Test-Path "$($_.FullName)\bundle-config.json" })
        $def = if ($last -and $last.Bundle) { $last.Bundle } elseif ($found) { $found[0].FullName } else { "" }
        if (-not $Yes -and $found) { Write-Host "`nBundles here: $(@($found | ForEach-Object { $_.Name }) -join '  ')" }
        $Bundle = Ask "Bundle folder" $def
        if (-not $Bundle) { throw "No bundle folder given" }
        if (-not [IO.Path]::IsPathRooted($Bundle)) { $Bundle = Join-Path $PSScriptRoot $Bundle }
    }
    $Bundle = [IO.Path]::GetFullPath($Bundle).TrimEnd('\')
    if (-not (Test-Path "$Bundle\bundle-config.json")) { throw "$Bundle is not a faro bundle (bundle-config.json missing)" }
    $cfg = Get-Content "$Bundle\bundle-config.json" -Raw | ConvertFrom-Json
    $LabUrl = $cfg.LabUrl
    $LabKey = if ($cfg.Lab -match '://|^git@') { Get-LabDir $LabUrl } else { $cfg.Lab }
    if ($Full) {
        if (-not (Test-Path "$Bundle\python\python.exe")) { throw "$Bundle has no python\ (not a complete bundle)" }
        Write-Host ("`nBundle: torch {0}, pymmcore {1}, plugins: {2}" -f $(if ($cfg.Torch) { $cfg.Torch } else { "-" }), $cfg.MMApi, (@($cfg.Plugins) -join ", "))
        if (-not $PSBoundParameters.ContainsKey("Models")) {
            $def = if ($last -and $last.Models) { $last.Models } else { "skip" }
            $Models = (AskChoice "Models (cellpose, convpaint weights; ~1.7 GB):" @("skip", "include") `
                @("leave out: the PC's bundle keeps its own (default)",
                  "include: the PC's bundle does not have them (e.g. a plugin added)") $def) -eq "include"
        }
    }
} else {
    if (-not $Lab) {
        $def = if ($last -and $last.Lab) { $last.Lab } else { "aoki" }
        if ($def -match '://|^git@') { $def = "other" }
        $Lab = AskChoice "Lab package:" (@($Labs.Keys) + "other") `
            (@($Labs.Values | ForEach-Object { $_.Label }) + "another lab package (git URL)") $def
    }
    foreach ($k in $Labs.Keys) { if ($Lab -eq $Labs[$k].Url) { $Lab = $k } }   # known URL -> its key
    if ($Labs.Contains($Lab)) { $LabUrl = $Labs[$Lab].Url; $LabKey = $Lab }
    else {
        $LabUrl = if ($Lab -match '://|^git@') { $Lab } else {
            $def = if ($last -and $last.LabUrl -and -not $Labs.Contains($last.Lab)) { $last.LabUrl } else { "" }
            Ask "Git URL of the lab package" $def }
        if (-not $LabUrl) { throw "No git URL given" }
        $Lab = $LabUrl; $LabKey = Get-LabDir $LabUrl
    }
}
$LabDir = Get-LabDir $LabUrl
$sameLab = $last -and $last.LabUrl -eq $LabUrl

# ---------------------------------------------------------------- 2. versions
# A shallow clone per repository in cache\repos\; fetches only the one commit.
function Get-Commit([string]$name, [string]$url, [string]$ref) {
    $dir = "$Cache\repos\$name"
    if (-not (Test-Path "$dir\.git")) {
        git init -q $dir; Check "git init"
        git -C $dir remote add origin $url
    } else { git -C $dir remote set-url origin $url }
    Write-Host "Fetching $name $ref ..."
    git -C $dir fetch -q --depth 1 --no-tags origin $ref 2>$null
    if ($LASTEXITCODE) {
        if ($ref -notmatch '^[0-9a-fA-F]{4,40}$') { throw "$name : '$ref' not found on $url (branch, tag or commit)" }
        # A short commit id: look it up in the history (no file contents), then fetch that commit
        $hist = "$Cache\repos\$name-history"
        if (-not (Test-Path "$hist\.git")) { git init -q $hist; git -C $hist remote add origin $url }
        else { git -C $hist remote set-url origin $url }
        git -C $hist fetch -q --filter=blob:none --no-tags origin "+refs/heads/*:refs/remotes/origin/*"
        Check "git fetch (history of $name)"
        $full = git -C $hist rev-parse --verify -q "$ref^{commit}"
        if (-not $full) { throw "$name : commit $ref not found on $url" }
        git -C $dir fetch -q --depth 1 --no-tags origin $full; Check "git fetch $name $full"
    }
    $commit = git -C $dir rev-parse FETCH_HEAD
    git -C $dir update-ref refs/heads/shipped $commit     # keeps it for the packing below
    return $commit
}
function Repo-Info([string]$dirName, [string]$src, [string]$commit, [string]$branch) {
    [ordered]@{
        Dir     = $dirName
        Commit  = (git -C $src rev-parse $commit)
        Short   = (git -C $src rev-parse --short $commit)
        Tree    = (git -C $src rev-parse "$commit^{tree}")
        Date    = (git -C $src log -1 --format=%cs $commit)
        Subject = (git -C $src log -1 --format=%s $commit)
        Branch  = $branch
        Pack    = ""
        Src     = $src
    }
}
$repos = @()
if ($Source -eq "bundle") {
    foreach ($d in @("faro", $LabDir)) {
        $dir = "$Bundle\$d"
        if (-not (Test-Path "$dir\.git")) { throw "$dir is not a git clone" }
        if (git -C $dir status --porcelain --untracked-files=no) {
            Write-Warning "$d has uncommitted changes: they are NOT in the update (only its commit $(git -C $dir rev-parse --short HEAD) is)"
        }
        $repos += Repo-Info $d $dir "HEAD" (git -C $dir rev-parse --abbrev-ref HEAD)
    }
} else {
    if (-not $FaroRef) { $FaroRef = Ask "`nfaro: branch, tag or commit" $(if ($last -and $last.FaroRef) { $last.FaroRef } else { "main" }) }
    if (-not $LabRef) { $LabRef = Ask "$LabDir`: branch, tag or commit" $(if ($sameLab -and $last.LabRef) { $last.LabRef } else { "main" }) }
    Write-Host ""
    $c = Get-Commit "faro" $FaroUrl $FaroRef
    $repos += Repo-Info "faro" "$Cache\repos\faro" $c $FaroRef
    $c = Get-Commit $LabDir $LabUrl $LabRef
    $repos += Repo-Info $LabDir "$Cache\repos\$LabDir" $c $LabRef
}
Write-Host "`nCode in the update:"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  {2}  {3}" -f $r.Dir, $r.Short, $r.Date, $r.Subject) }

# ---------------------------------------------------------------- 2b. git packages as wheels (code update)
# -Packages "name" or "name@ref", comma separated; "none"
$pkgRefs = [ordered]@{}
if (-not $Full) {
    if ($PSBoundParameters.ContainsKey("Packages")) {
        foreach ($t in @($Packages -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne "none" })) {
            $n, $ref = $t -split '@', 2
            if (-not $GitPkgs.Contains($n)) { throw "-Packages: unknown package '$n' (known: $(@($GitPkgs.Keys) -join ', '))" }
            $pkgRefs[$n] = $ref
        }
    } else {
        $def = if ($last -and $last.Packages) { @($last.Packages | Where-Object { $GitPkgs.Contains($_) }) } else { @() }
        $chosen = AskMulti "Packages from git, as wheels (installed on the PC with pip --no-deps; the other packages stay):" `
            @($GitPkgs.Keys) @($GitPkgs.Values | ForEach-Object { $_.Label }) $def
        foreach ($n in $chosen) { $pkgRefs[$n] = $null }
    }
}
# A clone with the history and the tags (blob:none: file contents only of what
# is checked out): the version of these packages comes from git (hatch-vcs,
# setuptools_scm), so a shallow clone would give a wrong one
function Get-PkgSource([string]$name, [string]$url, [string]$ref) {
    $dir = "$Cache\repos\pkg-$name"
    if (-not (Test-Path "$dir\.git")) {
        Write-Host "Cloning $name ..."
        git clone -q --filter=blob:none --no-checkout $url $dir; Check "git clone $name"
    } else {
        Write-Host "Fetching $name ..."
        git -C $dir remote set-url origin $url
        git -C $dir fetch -q --filter=blob:none --tags --force --prune origin "+refs/heads/*:refs/remotes/origin/*"
        Check "git fetch $name"
    }
    $commit = $null
    foreach ($c in @("refs/remotes/origin/$ref", $ref)) {
        $commit = git -C $dir rev-parse --verify -q "$c^{commit}" 2>$null
        if ($commit) { break }
    }
    if (-not $commit) { throw "$name : '$ref' not found on $url (branch, tag or commit)" }
    git -C $dir -c advice.detachedHead=false checkout -q -f --detach $commit; Check "git checkout $name"
    git -C $dir clean -q -f -d -x; Check "git clean $name"
    return $commit
}
$pkgs = @()
foreach ($n in @($pkgRefs.Keys)) {
    $p = $GitPkgs[$n]
    $ref = $pkgRefs[$n]; $branch = $ref
    if (-not $ref) {
        if ($Source -eq "bundle") {
            # The commit installed in the bundle (written by uv / pip at the install from git)
            $dist = Get-ChildItem "$Bundle\python\Lib\site-packages" -Directory -Filter "$($n -replace '-', '_')-*.dist-info" -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '-\d' } | Select-Object -First 1
            $du = if ($dist) { "$($dist.FullName)\direct_url.json" } else { "" }
            $info = if ($du -and (Test-Path $du)) { Get-Content $du -Raw | ConvertFrom-Json } else { $null }
            if (-not $info -or -not $info.vcs_info.commit_id) { throw "$n is not installed from git in $Bundle" }
            $ref = $info.vcs_info.commit_id
            $branch = if ($info.vcs_info.requested_revision) { $info.vcs_info.requested_revision } else { $ref.Substring(0, 7) }
        } else {
            $def = if ($last -and $last.PackageRefs -and $last.PackageRefs.$n) { $last.PackageRefs.$n } else { $p.Ref }
            $ref = Ask "$n`: branch, tag or commit" $def
            $branch = $ref
        }
    }
    $pkgRefs[$n] = $ref
    $c = Get-PkgSource $n $p.Url $ref
    $dir = "$Cache\repos\pkg-$n"
    $pkgs += [ordered]@{
        Name = $n; Module = $p.Module; Url = $p.Url; Ref = $branch; Commit = $c
        Short = (git -C $dir rev-parse --short $c); Date = (git -C $dir log -1 --format=%cs $c)
        Subject = (git -C $dir log -1 --format=%s $c); Version = ""; Wheel = ""; Src = $dir
    }
}
if ($pkgs.Count) {
    $uvCmd = Get-Command uv -ErrorAction SilentlyContinue
    if (-not $uvCmd) { throw "uv not found on PATH (needed to build the wheels)" }
    Write-Host "`nPackages in the update (wheels):"
    foreach ($p in $pkgs) { Write-Host ("  {0,-17} {1}  {2}  {3}" -f $p.Name, $p.Short, $p.Date, $p.Subject) }
}

# ---------------------------------------------------------------- 3. target, git, output
if (-not $Target) {
    $def = if ($sameLab -and $last.Target) { $last.Target } else { "C:\$LabDir" }
    $Target = Ask "`nBundle folder on the microscope PC (default in the window; can be changed there)" $def
}
if (-not $PSBoundParameters.ContainsKey("NoGit")) {
    $def = if ($last -and $last.Git) { $last.Git } else { "include" }
    $NoGit = (AskChoice "git for the update (MinGit, installed in the bundle's bin\git):" @("include", "skip") `
        @("include  (~22 MB; needed for the first update of a PC)",
          "leave out (the PC got it with an earlier update)") $def) -eq "skip"
}
if (-not $Name) { $Name = $LabKey }
if (-not $Out) {
    $def = if ($last -and $last.Out) { $last.Out } else { [Environment]::GetFolderPath("MyDocuments") }
    $Out = Ask "`nOutput folder" $def
}

$Torch = if ($Full -and $cfg.Torch) { $cfg.Torch } else { "notorch" }
$exeName = if ($Full) { "faro-full-update-$Name-$Torch-$Date.exe" } else { "faro-update-$Name-$Date.exe" }
Write-Host ""
Write-Host "Kind        : $(if ($Full) { "full (Python, packages, code; models $(if ($Models) { 'included' } else { 'left out' }))" } else { 'code' })"
Write-Host "Code from   : $(if ($Source -eq 'bundle') { $Bundle } else { 'GitHub' })"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  ({2}, {3})" -f $r.Dir, $r.Short, $r.Branch, $r.Date) }
if (-not $Full) {
    Write-Host "Packages    : $(if ($pkgs.Count) { 'wheels, installed with pip --no-deps' } else { 'none (the PC keeps its own)' })"
    foreach ($p in $pkgs) { Write-Host ("  {0,-16} {1}  ({2}, {3})" -f $p.Name, $p.Short, $p.Ref, $p.Date) }
}
Write-Host "Target      : $Target"
Write-Host "git         : $(if ($NoGit) { 'left out' } else { 'MinGit included' })"
Write-Host "Output      : $Out\$exeName"
if (-not $Yes) {
    $a = Read-Host "`nBuild? [Y/n]"
    if ($a -and $a -notmatch '^[yYjJ]') { Write-Host "Cancelled."; return }
}
if (-not $Yes) {   # the answers of the questions only
    [IO.File]::WriteAllText($LastFile, ([ordered]@{
        Kind = $(if ($Full) { "full" } else { "code" }); Models = $(if ($Models) { "include" } else { "skip" })
        Source = $Source; Bundle = $Bundle; Lab = $Lab; LabUrl = $LabUrl; FaroRef = $FaroRef; LabRef = $LabRef
        Target = $Target; Git = $(if ($NoGit) { "skip" } else { "include" }); Out = $Out
        Packages = @($pkgs | ForEach-Object { $_.Name })
        PackageRefs = $(if ($Source -eq "github") { $pkgRefs } elseif ($last -and $last.PackageRefs) { $last.PackageRefs } else { @{} })
    } | ConvertTo-Json), $NoBom)
}

# ---------------------------------------------------------------- payload
$stage = Join-Path $env:TEMP "faro-update-build-$(Get-Date -Format yyyyMMddHHmmss)"
$payload = "$stage\payload"
New-Item -ItemType Directory -Force $payload | Out-Null
try {
    # Snapshots: the commit's tree as git objects (files byte for byte as in git)
    foreach ($r in $repos) {
        $snap = "$payload\snapshots\$($r.Dir)"
        New-Item -ItemType Directory -Force $snap | Out-Null
        # Through files, not a PowerShell pipe (Windows PowerShell 5.1 changes
        # the bytes passed between programs)
        $list = "$stage\$($r.Dir)-objects.txt"; $shaFile = "$stage\$($r.Dir)-pack.txt"
        $p = Start-Process git -ArgumentList "-C", "`"$($r.Src)`"", "rev-list", "--objects", $r.Tree `
            -RedirectStandardOutput $list -NoNewWindow -Wait -PassThru
        if ($p.ExitCode) { throw "git rev-list $($r.Dir) failed" }
        $p = Start-Process git -ArgumentList "-C", "`"$($r.Src)`"", "pack-objects", "-q", "`"$snap\pack`"" `
            -RedirectStandardInput $list -RedirectStandardOutput $shaFile -NoNewWindow -Wait -PassThru
        if ($p.ExitCode) { throw "git pack-objects $($r.Dir) failed" }
        $sha = [IO.File]::ReadAllText($shaFile).Trim()
        Get-ChildItem $snap -File | Where-Object { $_.Extension -notin ".pack", ".idx" } | Remove-Item -Force
        $r.Pack = "pack-$sha"
        $r.Remove("Src")
        Write-Host ("Snapshot {0}: {1:N1} MB" -f $r.Dir, ((Get-Item "$snap\pack-$sha.pack").Length / 1MB))
    }

    # Git packages: a wheel each, built from the checked-out commit
    foreach ($p in $pkgs) {
        $tmpOut = "$stage\wheel-$($p.Name)"
        Write-Host "Building the wheel of $($p.Name) ..."
        & $uvCmd.Source build -q --wheel --out-dir $tmpOut $p.Src; Check "uv build $($p.Name)"
        $whl = @(Get-ChildItem $tmpOut -Filter *.whl)
        if ($whl.Count -ne 1) { throw "uv build $($p.Name): expected one wheel, got $($whl.Count)" }
        $whl = $whl[0]
        if ($whl.Name -notmatch '-none-any\.whl$') { Write-Warning "$($whl.Name) is not a pure-Python wheel: it fits only the PC's Python if built for it" }
        New-Item -ItemType Directory -Force "$payload\wheels" | Out-Null
        Move-Item $whl.FullName "$payload\wheels\$($whl.Name)"
        $p.Wheel = $whl.Name
        $p.Version = ($whl.Name -split '-')[1]
        $p.Remove("Src")
        Write-Host ("Wheel {0} ({1:N1} MB)" -f $whl.Name, ($whl.Length / 1MB))
    }

    # Updater (Windows line endings for cmd and Windows PowerShell 5.1)
    foreach ($f in "update.ps1", "update.cmd") {
        $text = [IO.File]::ReadAllText("$PSScriptRoot\updater\$f") -replace "`r?`n", "`r`n"
        [IO.File]::WriteAllText("$payload\$f", $text, $NoBom)
    }

    # MinGit
    $gitVersion = $null
    if (-not $NoGit) {
        if (-not $GitZip) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = "SilentlyContinue"
            try {
                $rel = Invoke-RestMethod "https://api.github.com/repos/git-for-windows/git/releases/latest" -Headers @{ "User-Agent" = "faro-bundle-builder" }
                $asset = $rel.assets | Where-Object { $_.name -match '^MinGit-[\d.]+-64-bit\.zip$' } | Select-Object -First 1
                $GitZip = "$Cache\$($asset.name)"
                if (-not (Test-Path $GitZip)) {
                    Write-Host "Downloading $($asset.name) ..."
                    Invoke-WebRequest $asset.browser_download_url -OutFile "$GitZip.part" -UseBasicParsing
                    Move-Item "$GitZip.part" $GitZip -Force
                }
            } catch {
                $GitZip = (Get-ChildItem "$Cache\MinGit-*-64-bit.zip" -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending | Select-Object -First 1).FullName
                if (-not $GitZip) { throw "MinGit could not be downloaded ($_); give one with -GitZip or leave git out" }
                Write-Warning "No connection to GitHub: using $GitZip"
            }
        }
        Expand-Archive -LiteralPath $GitZip -DestinationPath "$payload\git" -Force
        $gitVersion = (& "$payload\git\cmd\git.exe" --version)
        Write-Host "MinGit: $gitVersion"
    }

    $manifest = [ordered]@{
        Format = 1; Kind = $(if ($Full) { "full" } else { "code" }); Date = $Date; Name = $Name; Target = $Target
        LabUrl = $LabUrl; LabDir = $LabDir; Git = $gitVersion; Repos = $repos
    }
    if ($pkgs.Count) { $manifest.Packages = @($pkgs) }
    if ($Full) {
        $manifest.BundleDir = "b"
        $manifest.Models = [bool]$Models
        $manifest.Variant = [ordered]@{ Torch = $cfg.Torch; MMApi = $cfg.MMApi; Plugins = @($cfg.Plugins) }
    }
    [IO.File]::WriteAllText("$payload\manifest.json", ($manifest | ConvertTo-Json -Depth 5), $NoBom)

    # The SFX module deletes its temp folder afterwards: no read-only files
    Get-ChildItem $payload -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

    # ------------------------------------------------------------ .exe
    Push-Location $payload
    try { & $sevenZip a -t7z -mx=7 -bso0 -bsp0 "$stage\payload.7z" *; Check "7-Zip" } finally { Pop-Location }
    if ($Full) {
        # The bundle as b\ (short: 7zSD unpacks under %TEMP%, Windows paths are
        # limited to 260 characters), through a directory link instead of a copy.
        # Not in it: the clones (the update has their snapshots), what belongs to
        # the PC's bundle, and the big models (unless -Models).
        cmd /c mklink /J "$stage\b" "$Bundle" | Out-Null
        if (-not (Test-Path "$stage\b\python")) { throw "could not link $Bundle" }
        $ex = @("-x!b\faro", "-x!b\$LabDir", "-x!b\update-backups", "-x!b\update-history.txt",
                "-x!b\Micro-Manager*", "-x!b\.python-download")
        if (-not $Models) {
            foreach ($m in @(Get-ChildItem "$Bundle\models" -Directory -ErrorAction SilentlyContinue)) {
                if ($m.Name -ne "pyconify") { $ex += "-x!b\models\$($m.Name)" }   # icons: new faro, new icons
            }
        }
        Write-Host "Packing the bundle (a few minutes) ..."
        Push-Location $stage
        try { & $sevenZip a -t7z -mx=1 -mmt=on -bso0 -bsp1 "$stage\payload.7z" b @ex; Check "7-Zip (bundle)" }
        finally { Pop-Location; cmd /c rmdir "$stage\b" }   # removes only the link
    }
    # 7zSD: unpack to %TEMP%, run update.cmd (through cmd.exe, quoted for paths
    # with spaces), delete the folder when the window is closed
    $config = ";!@Install@!UTF-8!`r`nTitle=`"faro update $Date`"`r`nDirectory=`"`"`r`n" +
              "RunProgram=`"cmd.exe /c \`"%%T\\update.cmd\`"`"`r`n;!@InstallEnd@!`r`n"
    New-Item -ItemType Directory -Force $Out | Out-Null
    $exe = Join-Path $Out $exeName
    $fs = [IO.File]::Create($exe)
    try {
        foreach ($part in @([IO.File]::ReadAllBytes($sfx), $NoBom.GetBytes($config))) { $fs.Write($part, 0, $part.Length) }
        $arc = [IO.File]::OpenRead("$stage\payload.7z")      # streamed: can be over 2 GB
        try { $arc.CopyTo($fs) } finally { $arc.Close() }
    } finally { $fs.Close() }
} finally {
    # The link first (rmdir removes only the link); then the temp folder
    if (Test-Path "$stage\b") { cmd /c rmdir "$stage\b" }
    if (-not (Test-Path "$stage\b")) { Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue }
}
$size = (Get-Item $exe).Length
Write-Host ("`nUpdate: {0} ({1:N1} MB)" -f $exe, ($size / 1MB))
# Windows does not start an .exe of 4 GB or more ("not a valid application")
if ($size -ge 4GB) {
    Write-Warning "4 GB or more: Windows will not start this .exe. Leave the models out, or fewer plugins."
}
Write-Host "On the microscope PC: close napari, double-click it, check the folder, Update."
