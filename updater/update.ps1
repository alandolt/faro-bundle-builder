# faro bundle updater (Windows PowerShell 5.1 and newer).
#
# Normally started by the self-extracting update .exe (make-update.ps1), from the
# folder it unpacked: manifest.json, snapshots\<repo>\pack-*.pack/.idx and
# optionally git\ (MinGit).
#
#   update.ps1                              window: choose the bundle folder, update
#   update.ps1 -Bundle C:\faro-aoki -Yes    no window (console), e.g. for tests
#   update.ps1 -Undo <backup folder>        undo that update (undo.bat in the folder)
#
# What an update does in faro\ and the lab package (e.g. faro-aoki\):
#   - the snapshot (exact file tree of the latest commit) becomes a new commit
#     on top of what the bundle has; no history is needed
#   - your own new files are kept; one with the name of a new upstream file is
#     renamed to <name>.local-<date>.<ext>
#   - your changes to existing files are kept and merged with the update line
#     by line; where you and the update both added lines at the same place,
#     both are kept; where both changed the same lines, the update wins (your
#     file is in the backup)
#   - if anything fails in a repository, it is put back as it was
#   - a notebook (.ipynb) you changed that the update also changes is not merged:
#     yours is kept as <name>.local-<date>.ipynb
#   - every file you changed is copied to update-backups\<date>\ first
param(
    [string]$Bundle = "",
    [switch]$Yes,
    [string]$Undo = ""
)
$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Stamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
$Today = Get-Date -Format "yyyy-MM-dd"
$Utf8 = New-Object Text.UTF8Encoding $false
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# ---------------------------------------------------------------- log
$script:LogBox = $null
$script:LogText = New-Object Text.StringBuilder
function Log([string]$msg = "", [string]$color = "") {
    [void]$script:LogText.AppendLine($msg)
    if ($script:LogBox) {
        $script:LogBox.AppendText($msg + "`r`n")
        [System.Windows.Forms.Application]::DoEvents()
    } elseif ($color) { Write-Host $msg -ForegroundColor $color } else { Write-Host $msg }
}

# ---------------------------------------------------------------- git
# Windows command line quoting (CommandLineToArgvW rules)
function Quote-Arg([string]$a) {
    if ($a -eq "") { return '""' }
    if ($a -notmatch '[\s"]') { return $a }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('"'); $bs = 0
    foreach ($ch in $a.ToCharArray()) {
        if ($ch -eq '\') { $bs++; continue }
        if ($ch -eq '"') { [void]$sb.Append('\' * (2 * $bs + 1)) }
        elseif ($bs) { [void]$sb.Append('\' * $bs) }
        $bs = 0
        [void]$sb.Append($ch)
    }
    [void]$sb.Append('\' * (2 * $bs)); [void]$sb.Append('"')
    $sb.ToString()
}
$script:Git = $null
$script:GitCfg = @()
# Runs git in $Dir. Returns Code, Out, Err and Lines (non-empty lines of Out).
# -OutFile: stdout goes byte for byte into that file (file contents).
function Invoke-Git([string]$Dir, [string[]]$GitArgs, [switch]$AllowFail, [string]$OutFile = "") {
    $all = @("-C", $Dir) + $script:GitCfg + $GitArgs
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Git
    $psi.Arguments = (@($all | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8
    $psi.StandardErrorEncoding = $Utf8
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = ""
    if ($OutFile) {
        $fs = [IO.File]::Create($OutFile)
        try { $p.StandardOutput.BaseStream.CopyTo($fs) } finally { $fs.Close() }
    } else { $out = $p.StandardOutput.ReadToEnd() }
    $p.WaitForExit()
    $err = $errTask.Result
    if ($p.ExitCode -and -not $AllowFail) {
        throw "git $($GitArgs -join ' ') failed in $Dir (exit code $($p.ExitCode)):`n$err$out"
    }
    [pscustomobject]@{
        Code = $p.ExitCode; Out = $out; Err = $err
        Lines = @($out -split "`r?`n" | Where-Object { $_ -ne "" })
    }
}
function Git-Value([string]$Dir, [string[]]$GitArgs) { (Invoke-Git $Dir $GitArgs).Out.Trim() }
function Git-Exists([string]$Dir, [string]$Rev) {
    (Invoke-Git $Dir @("rev-parse", "--verify", "-q", $Rev) -AllowFail).Code -eq 0
}
function Find-Git([string]$bundle) {
    foreach ($c in @("$Here\git\cmd\git.exe", "$bundle\bin\git\cmd\git.exe")) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    $g = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    return $null
}
function Get-GitVersion([string]$exe) {
    if (-not (Test-Path -LiteralPath $exe)) { return $null }
    $v = & $exe --version
    if ($v -match '(\d+\.\d+\.\d+)') { return [version]$Matches[1] }
    return $null
}
# Same settings as the clones were made with. core.autocrlf: the bundle's
# checkouts have Windows line endings when they were cloned with autocrlf=true
# (Git for Windows' default); MinGit may differ, so it is set explicitly.
function Set-GitConfig([string]$bundle) {
    $crlf = "false"
    $probe = Join-Path $bundle "faro\pyproject.toml"
    if ((Test-Path -LiteralPath $probe) -and ([IO.File]::ReadAllText($probe) -match "`r`n")) { $crlf = "true" }
    $script:GitCfg = @(
        "-c", "core.autocrlf=$crlf", "-c", "core.quotepath=false", "-c", "core.longpaths=true",
        "-c", "safe.directory=*", "-c", "gc.auto=0", "-c", "advice.detachedHead=false",
        # No rename detection: similar files (e.g. two generated Micro-Manager
        # configs) would be taken as one renamed file, and a change to the
        # deleted one would land in the other
        "-c", "merge.renames=false", "-c", "diff.renames=false",
        "-c", "user.name=faro updater", "-c", "user.email=faro-updater@localhost")
}

# ---------------------------------------------------------------- bundle
function Get-LabDir([string]$url) { ($url.TrimEnd('/') -split '[/:]')[-1] -replace '\.git$', '' }
function Norm-Url([string]$u) { ("$u".Trim().TrimEnd('/') -replace '\.git$', '').ToLowerInvariant() }
function Read-Json([string]$path) { [IO.File]::ReadAllText($path) | ConvertFrom-Json }

# "" if $p is a bundle this update fits, else the reason why not
function Test-Bundle([string]$p) {
    if (-not $p) { return "No folder chosen" }
    if (-not (Test-Path -LiteralPath (Join-Path $p "bundle-config.json"))) { return "No faro bundle in this folder (bundle-config.json missing)" }
    try { $cfg = Read-Json (Join-Path $p "bundle-config.json") } catch { return "bundle-config.json cannot be read" }
    if ((Norm-Url $cfg.LabUrl) -ne (Norm-Url $Manifest.LabUrl)) {
        return "This update is for $($Manifest.LabDir); this bundle has $(Get-LabDir $cfg.LabUrl)"
    }
    foreach ($r in $Manifest.Repos) {
        if (-not (Test-Path -LiteralPath (Join-Path $p "$($r.Dir)\.git"))) { return "$($r.Dir)\ in this folder is not a git clone" }
    }
    return ""
}
# The default folder of the update, else a fitting bundle at the top of a drive
function Find-Bundle {
    if (-not (Test-Bundle $Manifest.Target)) { return $Manifest.Target }
    # Local drives and USB sticks only (a network drive can take long to answer)
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object {
        $_.IsReady -and ($_.DriveType -eq "Fixed" -or $_.DriveType -eq "Removable") })
    foreach ($d in $drives) {
        foreach ($c in @(Get-ChildItem -LiteralPath $d.RootDirectory.FullName -Directory -ErrorAction SilentlyContinue)) {
            if (-not (Test-Bundle $c.FullName)) { return $c.FullName }
        }
    }
    return $Manifest.Target
}
# Programs running from the bundle's Python (napari, Jupyter, ...)
function Get-BundleProcesses([string]$p) {
    $py = (Join-Path $p "python").TrimEnd('\').ToLowerInvariant() + "\"
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch { }
        $path -and $path.ToLowerInvariant().StartsWith($py)
    })
}

# ---------------------------------------------------------------- update of one repository
# a/b/name.ext -> a/b/name.local-<date>.ext (a free name)
function Get-LocalName([string]$dir, [string]$rel) {
    $folder = Split-Path $rel -Parent
    $leaf = Split-Path $rel -Leaf
    $ext = [IO.Path]::GetExtension($leaf)
    $base = [IO.Path]::GetFileNameWithoutExtension($leaf)
    $n = 1
    while ($true) {
        $suffix = if ($n -eq 1) { "" } else { "-$n" }
        $name = "$base.local-$Today$suffix$ext"
        $cand = if ($folder) { "$folder/$name" } else { $name }
        if (-not (Test-Path -LiteralPath (Join-Path $dir $cand))) { return ($cand -replace '\\', '/') }
        $n++
    }
}
function Win([string]$rel) { $rel -replace '/', '\' }
# Same bytes? (.NET only: no module needed)
function Test-SameFile([string]$a, [string]$b) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        [Convert]::ToBase64String($sha.ComputeHash([IO.File]::ReadAllBytes($a))) -eq
            [Convert]::ToBase64String($sha.ComputeHash([IO.File]::ReadAllBytes($b)))
    } finally { $sha.Dispose() }
}
function Copy-Into([string]$src, [string]$dst) {
    New-Item -ItemType Directory -Force (Split-Path $dst -Parent) | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
}

# Conflict blocks of "git merge-file --diff3" (markers of $MarkerSize characters):
#   both sides only added lines (nothing there before) -> keep both, the update's first
#   both changed the same lines                         -> the update's lines
# Text in Latin-1: every byte stays as it is, whatever the file's encoding.
$MarkerSize = 15
function Resolve-Blocks([string]$text) {
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lt = '<' * $MarkerSize; $bar = '|' * $MarkerSize; $eq = '=' * $MarkerSize; $gt = '>' * $MarkerSize
    $out = New-Object Text.StringBuilder
    $parts = @{ ours = (New-Object Text.StringBuilder); base = (New-Object Text.StringBuilder); theirs = (New-Object Text.StringBuilder) }
    $state = "text"; $both = 0; $theirsWon = 0
    foreach ($line in [regex]::Split($text, '(?<=\n)')) {
        if ($line -eq "") { continue }
        $t = $line.TrimEnd("`r", "`n")
        if ($state -eq "text") {
            if ($t.StartsWith("$lt ")) { $state = "ours"; foreach ($p in $parts.Values) { [void]$p.Clear() } }
            else { [void]$out.Append($line) }
        } elseif ($state -eq "ours" -and $t.StartsWith("$bar ")) { $state = "base" }
        elseif ($state -eq "base" -and $t -eq $eq) { $state = "theirs" }
        elseif ($state -eq "theirs" -and $t.StartsWith("$gt ")) {
            $theirs = $parts.theirs.ToString()
            [void]$out.Append($theirs)
            if ($parts.base.Length -eq 0) {
                if ($theirs -and -not $theirs.EndsWith("`n")) { [void]$out.Append($nl) }
                [void]$out.Append($parts.ours.ToString())
                $both++
            } else { $theirsWon++ }
            $state = "text"
        } else { [void]$parts[$state].Append($line) }
    }
    if ($state -ne "text") { throw "unexpected merge output" }
    [pscustomobject]@{ Text = $out.ToString(); Both = $both; TheirsWon = $theirsWon }
}

# Conflict of a re-applied local change in $f: merge line by line (see
# Resolve-Blocks); a file that cannot be merged (binary): the update's file.
function Resolve-Conflict([string]$dir, [string]$f, [string]$stash, [string]$new, [string]$tmp) {
    $hasBase = Git-Exists $dir "$stash^1:$f"
    $hasLocal = Git-Exists $dir "$stash`:$f"
    $hasUp = Git-Exists $dir "$new`:$f"
    if ($hasBase -and $hasLocal -and $hasUp -and $f -notlike '*.ipynb') {
        $L = Join-Path $tmp "local"; $B = Join-Path $tmp "base"; $U = Join-Path $tmp "upstream"; $M = Join-Path $tmp "merged"
        Invoke-Git $dir @("cat-file", "blob", "$stash`:$f") -OutFile $L | Out-Null
        Invoke-Git $dir @("cat-file", "blob", "$stash^1:$f") -OutFile $B | Out-Null
        Invoke-Git $dir @("cat-file", "blob", "$new`:$f") -OutFile $U | Out-Null
        # exit code: number of conflicts (0-127), 255 = cannot merge (binary)
        # (PowerShell variable names ignore case: $merge, not $m next to $M)
        $merge = Invoke-Git $dir @("merge-file", "-p", "--diff3", "--marker-size=$MarkerSize",
            "-L", "yours", "-L", "base", "-L", "update", $L, $B, $U) -AllowFail -OutFile $M
        if ($merge.Code -ge 0 -and $merge.Code -le 127) {
            $latin = [Text.Encoding]::GetEncoding(28591)
            $res = Resolve-Blocks ($latin.GetString([IO.File]::ReadAllBytes($M)))
            [IO.File]::WriteAllBytes($M, $latin.GetBytes($res.Text))
            # Into the index and out again: the file gets the line endings and
            # attributes of the repository, like any checked-out file.
            $blob = Git-Value $dir @("hash-object", "-w", "--no-filters", $M)
            $mode = (Git-Value $dir @("ls-tree", $new, "--", $f)).Split(' ')[0]
            Invoke-Git $dir @("update-index", "--cacheinfo", "$mode,$blob,$f") | Out-Null
            Invoke-Git $dir @("checkout-index", "-f", "--", $f) | Out-Null
            $how = @()
            if ($res.Both) { $how += "where you and the update both added lines at the same place, both are kept" }
            if ($res.TheirsWon) { $how += "where both changed the same lines, the update won" }
            return "merged, your other changes kept; " + ($how -join "; ") + " (your file is in the backup)"
        }
    }
    if ($hasUp) {
        Invoke-Git $dir @("checkout", $new, "--", $f) | Out-Null
        return "the update's version (yours is in the backup)"
    }
    $full = Join-Path $dir (Win $f)
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Force }
    return "removed by the update (yours is in the backup)"
}

function Update-Repo([string]$bundle, $r, [string]$backup) {
    $dir = Join-Path $bundle $r.Dir
    $res = [ordered]@{
        Dir = $r.Dir; Status = ""; OldHead = ""; NewHead = ""; Upstream = $r.Commit; After = ""
        Backed = @(); Renamed = @(); NotebookCopies = @(); Conflicts = @(); Kept = @()
    }
    foreach ($f in "MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "index.lock") {
        if (Test-Path -LiteralPath (Join-Path $dir ".git\$f")) {
            throw "$($r.Dir): git is busy (.git\$f exists): finish or abort that first"
        }
    }
    $old = Git-Value $dir @("rev-parse", "HEAD")
    $res.OldHead = $old

    # 1. The snapshot's objects into the repository
    $packDir = Join-Path $dir ".git\objects\pack"
    foreach ($ext in "pack", "idx") {
        Copy-Item -LiteralPath (Join-Path $Here "snapshots\$($r.Dir)\$($r.Pack).$ext") -Destination $packDir -Force
    }
    if ((Invoke-Git $dir @("cat-file", "-t", $r.Tree) -AllowFail).Out.Trim() -ne "tree") {
        throw "$($r.Dir): the update's files cannot be read (damaged download?)"
    }
    if ((Git-Value $dir @("rev-parse", "HEAD^{tree}")) -eq $r.Tree) {
        $res.Status = "uptodate"; $res.NewHead = $old
        Log "$($r.Dir): already up to date ($($r.Short))"
        return $res
    }
    $new = Git-Value $dir @("commit-tree", $r.Tree, "-p", $old,
        "-m", "faro update $Today`: $($r.Dir) $($r.Short)",
        "-m", "upstream $($r.Commit) ($($r.Branch), $($r.Date))`n$($r.Subject)")

    Invoke-Git $dir @("update-index", "-q", "--refresh") -AllowFail | Out-Null
    $newFiles = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($l in (Invoke-Git $dir @("ls-tree", "-r", "--name-only", $r.Tree)).Lines) { [void]$newFiles.Add($l) }
    $upChanged = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($l in (Invoke-Git $dir @("diff", "--name-only", "--no-renames", $old, $new)).Lines) { [void]$upChanged.Add($l) }
    $local = @((Invoke-Git $dir @("diff", "--name-only", "--no-renames", "HEAD")).Lines)

    # 2. Backup of every file you changed
    foreach ($f in $local) {
        $src = Join-Path $dir (Win $f)
        if (Test-Path -LiteralPath $src -PathType Leaf) {
            Copy-Into $src (Join-Path $backup "$($r.Dir)\$(Win $f)")
            $res.Backed += $f
        }
    }
    $stash = ""
    try {
        # 3. Notebooks changed by you and by the update: yours under a new name
        foreach ($f in $local) {
            if ($f -notlike '*.ipynb' -or -not $upChanged.Contains($f)) { continue }
            $src = Join-Path $dir (Win $f)
            if (Test-Path -LiteralPath $src -PathType Leaf) {
                $to = Get-LocalName $dir $f
                Copy-Item -LiteralPath $src -Destination (Join-Path $dir (Win $to))
                $res.NotebookCopies += [ordered]@{ From = $f; To = $to }
            }
            Invoke-Git $dir @("checkout", "HEAD", "--", $f) | Out-Null
        }
        # 4. Your new files with the name of a new file of the update: renamed
        #    (unless they are the same file)
        foreach ($u in (Invoke-Git $dir @("ls-files", "--others")).Lines) {
            if (-not $newFiles.Contains($u)) { continue }
            $hash = (Invoke-Git $dir @("hash-object", "--path=$u", "--", $u) -AllowFail).Out.Trim()
            $blob = (Invoke-Git $dir @("rev-parse", "$new`:$u") -AllowFail).Out.Trim()
            if ($hash -and $hash -eq $blob) {
                # Same file: it stays; backed up, so an undo puts it back
                Copy-Into (Join-Path $dir (Win $u)) (Join-Path $backup "$($r.Dir)\$(Win $u)")
                $res.Backed += $u
                continue
            }
            $to = Get-LocalName $dir $u
            Move-Item -LiteralPath (Join-Path $dir (Win $u)) -Destination (Join-Path $dir (Win $to))
            $res.Renamed += [ordered]@{ From = $u; To = $to }
        }
        # 5. Put your changes aside, move to the update, put them back
        if ((Invoke-Git $dir @("status", "--porcelain", "--untracked-files=no")).Lines.Count) {
            Invoke-Git $dir @("stash", "push", "-m", "faro update $Stamp") | Out-Null
            $stash = Git-Value $dir @("rev-parse", "refs/stash")
            Invoke-Git $dir @("update-ref", "refs/faro-update/$Stamp", $stash) | Out-Null   # kept for undo / by hand
        }
        Invoke-Git $dir @("reset", "-q", "--hard", $new) | Out-Null
        if ($stash) {
            $ap = Invoke-Git $dir @("stash", "apply", $stash) -AllowFail
            # Test of the rollback: FARO_UPDATE_TEST_FAIL=<repo folder> fails here
            if ($env:FARO_UPDATE_TEST_FAIL -eq $r.Dir) { throw "test failure (FARO_UPDATE_TEST_FAIL)" }
            $conf = @((Invoke-Git $dir @("diff", "--name-only", "--diff-filter=U")).Lines)
            if ($ap.Code -and -not $conf.Count) { throw "your changes could not be put back on the update: $($ap.Err)" }
            $tmp = Join-Path $backup ".merge-tmp"
            New-Item -ItemType Directory -Force $tmp | Out-Null
            foreach ($f in $conf) {
                $how = Resolve-Conflict $dir $f $stash $new $tmp
                $res.Conflicts += [ordered]@{ File = $f; Result = $how }
            }
            Remove-Item -LiteralPath $tmp -Recurse -Force
            Invoke-Git $dir @("reset", "-q") | Out-Null   # nothing staged; the files stay as they are
            if ((Git-Value $dir @("rev-parse", "stash@{0}")) -eq $stash) { Invoke-Git $dir @("stash", "drop", "-q") | Out-Null }
        }
        $res.Kept = @((Invoke-Git $dir @("diff", "--name-only", "HEAD")).Lines)
        # State right after the update (an undo saves only what changed after it)
        $after = Git-Value $dir @("stash", "create")
        if (-not $after) { $after = $new }
        Invoke-Git $dir @("update-ref", "refs/faro-update/$Stamp-after", $after) | Out-Null
        $res.After = $after
    } catch {
        # Anything failed: this repository back to exactly how it was
        $err = $_.Exception.Message
        try {
            Invoke-Git $dir @("reset", "-q", "--hard", $old) | Out-Null
            if ($stash) {
                Invoke-Git $dir @("stash", "apply", $stash) | Out-Null
                Invoke-Git $dir @("reset", "-q") | Out-Null
                if ((Git-Value $dir @("rev-parse", "stash@{0}")) -eq $stash) { Invoke-Git $dir @("stash", "drop", "-q") | Out-Null }
            }
            foreach ($f in @($res.Backed)) {
                $src = Join-Path $backup "$($r.Dir)\$(Win $f)"
                if (Test-Path -LiteralPath $src) { Copy-Into $src (Join-Path $dir (Win $f)) }
            }
            foreach ($x in @($res.NotebookCopies)) {
                $to = Join-Path $dir (Win $x.To)
                if (Test-Path -LiteralPath $to) { Remove-Item -LiteralPath $to -Force }
            }
            foreach ($x in @($res.Renamed)) {
                $from = Join-Path $dir (Win $x.From); $to = Join-Path $dir (Win $x.To)
                if ((Test-Path -LiteralPath $to) -and -not (Test-Path -LiteralPath $from)) { Move-Item -LiteralPath $to -Destination $from }
            }
            $back = "put back as it was"
        } catch {
            $back = "could NOT be put back automatically: your files are in $backup (and in git: refs/faro-update/$Stamp)"
        }
        throw "$($r.Dir): $err`n$($r.Dir) $back."
    }
    $res.NewHead = $new
    $res.Status = "updated"
    Log "$($r.Dir): updated $($old.Substring(0, 7)) -> $($r.Short) (upstream $($r.Date): $($r.Subject))"
    return $res
}

# ---------------------------------------------------------------- whole update
function Install-Git([string]$bundle) {
    $src = Join-Path $Here "git"
    $exe = Join-Path $src "cmd\git.exe"
    if (-not (Test-Path -LiteralPath $exe)) { return }
    $dst = Join-Path $bundle "bin\git"
    $vNew = Get-GitVersion $exe
    $vOld = Get-GitVersion (Join-Path $dst "cmd\git.exe")
    if ($vOld -and $vOld -ge $vNew) { return }
    robocopy $src $dst /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "copying git to $dst failed" }
    Log "git $vNew installed in bin\git"
}

function Write-Summary($results, [string]$backup) {
    Log ""
    foreach ($res in $results) {
        if ($res.Status -ne "updated") { continue }
        foreach ($x in $res.Renamed) { Log "  $($res.Dir)\$(Win $x.From): yours renamed to $(Split-Path (Win $x.To) -Leaf) (the update has a file with that name)" }
        foreach ($x in $res.NotebookCopies) { Log "  $($res.Dir)\$(Win $x.From): the update's version; yours kept as $(Split-Path (Win $x.To) -Leaf)" }
        foreach ($x in $res.Conflicts) { Log "  $($res.Dir)\$(Win $x.File): $($x.Result)" }
        if ($res.Kept.Count) {
            Log "  $($res.Dir): your changes kept in $($res.Kept.Count) file(s):"
            foreach ($f in $res.Kept) { Log "      $(Win $f)" }
        }
    }
    Log ""
    Log "Backup of your changed files and undo: $backup\undo.bat"
}

function Start-Update([string]$bundle) {
    $bundle = [IO.Path]::GetFullPath($bundle).TrimEnd('\')
    Log "faro update $($Manifest.Date) -> $bundle"
    Install-Git $bundle
    $script:Git = Find-Git $bundle
    if (-not $script:Git) { throw "git not found (this update has no git\ and the bundle has no bin\git)" }
    Set-GitConfig $bundle

    $backup = Join-Path $bundle "update-backups\$Stamp"
    New-Item -ItemType Directory -Force $backup | Out-Null
    Copy-Item -LiteralPath (Join-Path $Here "update.ps1") -Destination $backup
    Copy-Item -LiteralPath (Join-Path $Here "manifest.json") -Destination $backup
    [IO.File]::WriteAllText((Join-Path $backup "undo.bat"), (@(
        "@echo off",
        "rem Undoes the faro update of ${Stamp}: back to the code before it, with your files.",
        "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%~dp0update.ps1`" -Undo `"%~dp0.`"",
        "pause") -join "`r`n") + "`r`n", (New-Object Text.ASCIIEncoding))

    $results = @()
    $logFile = Join-Path $backup "update-log.json"
    try {
        foreach ($r in $Manifest.Repos) {
            $results += Update-Repo $bundle $r $backup
            [IO.File]::WriteAllText($logFile, ([ordered]@{ Stamp = $Stamp; Update = $Manifest.Date; Repos = $results } | ConvertTo-Json -Depth 6), $Utf8)
        }
    } catch {
        $msg = $_.Exception.Message
        $done = @($results | Where-Object { $_.Status -eq "updated" })
        if ($done.Count) {
            $names = @($done | ForEach-Object { $_.Dir }) -join ", "
            [IO.File]::AppendAllText((Join-Path $bundle "update-history.txt"),
                "$Stamp  update $($Manifest.Date): only $names (then an error)`r`n", $Utf8)
            $msg += "`n`nAlready updated before the error: $names. Run the update again, or undo it: $backup\undo.bat"
        }
        throw $msg
    } finally {
        [IO.File]::WriteAllText((Join-Path $backup "update.log"), $script:LogText.ToString(), $Utf8)
    }
    if (-not @($results | Where-Object { $_.Status -eq "updated" }).Count) {
        Remove-Item -LiteralPath $backup -Recurse -Force
        $parent = Split-Path $backup -Parent
        if (-not (Get-ChildItem -LiteralPath $parent -Force)) { Remove-Item -LiteralPath $parent -Force }
        Log ""
        Log "This folder already has this version: nothing was changed."
        return $null
    }
    $line ="$Stamp  update $($Manifest.Date): " + (@($results | ForEach-Object {
        if ($_.Status -eq "updated") { "$($_.Dir) $($_.OldHead.Substring(0, 7)) -> $($_.NewHead.Substring(0, 7)) (upstream $($_.Upstream.Substring(0, 7)))" }
        else { "$($_.Dir) up to date" } }) -join ", ")
    [IO.File]::AppendAllText((Join-Path $bundle "update-history.txt"), $line + "`r`n", $Utf8)
    Write-Summary $results $backup
    [IO.File]::WriteAllText((Join-Path $backup "update.log"), $script:LogText.ToString(), $Utf8)
    return $backup
}

# ---------------------------------------------------------------- undo
function Start-UndoUpdate([string]$backup) {
    $backup = [IO.Path]::GetFullPath($backup).TrimEnd('\')
    $bundle = Split-Path (Split-Path $backup -Parent) -Parent
    $log = Read-Json (Join-Path $backup "update-log.json")
    $script:Git = Find-Git $bundle
    if (-not $script:Git) { throw "git not found (bundle has no bin\git)" }
    Set-GitConfig $bundle
    $repos = @($log.Repos | Where-Object { $_.Status -eq "updated" })
    foreach ($res in $repos) {
        $dir = Join-Path $bundle $res.Dir
        if ((Git-Value $dir @("rev-parse", "HEAD")) -ne $res.NewHead) {
            throw "$($res.Dir) changed after this update (a newer update or a commit): undo that one first"
        }
    }
    Log "Undo of the faro update $($log.Update) (applied $($log.Stamp)) in $bundle"
    if (-not $Yes) {
        $a = Read-Host "Back to the code before this update? Changes you made since are saved first. [y/N]"
        if ($a -notmatch '^[yYjJ]') { Log "Cancelled."; return }
    }
    $undoStamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
    foreach ($res in $repos) {
        $dir = Join-Path $bundle $res.Dir
        # Changes made since the update: saved before they are reset
        $now = Git-Value $dir @("stash", "create")
        if (-not $now) { $now = $res.NewHead }
        $since = if ($res.After) { @((Invoke-Git $dir @("diff", "--name-only", $res.After, $now)).Lines) }
                 else { @((Invoke-Git $dir @("diff", "--name-only", "HEAD")).Lines) }
        foreach ($f in $since) {
            $src = Join-Path $dir (Win $f)
            if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-Into $src (Join-Path $backup "before-undo-$undoStamp\$($res.Dir)\$(Win $f)") }
        }
        Invoke-Git $dir @("reset", "-q", "--hard", $res.OldHead) | Out-Null
        foreach ($f in @($res.Backed)) {
            $src = Join-Path $backup "$($res.Dir)\$(Win $f)"
            if (Test-Path -LiteralPath $src) { Copy-Into $src (Join-Path $dir (Win $f)) }
        }
        foreach ($x in @($res.Renamed)) {
            $from = Join-Path $dir (Win $x.From); $to = Join-Path $dir (Win $x.To)
            if ((Test-Path -LiteralPath $to) -and -not (Test-Path -LiteralPath $from)) { Move-Item -LiteralPath $to -Destination $from }
        }
        # Notebook copies the update made: gone again if the same as the restored file
        foreach ($x in @($res.NotebookCopies)) {
            $from = Join-Path $dir (Win $x.From); $to = Join-Path $dir (Win $x.To)
            if ((Test-Path -LiteralPath $to) -and (Test-Path -LiteralPath $from) -and (Test-SameFile $to $from)) {
                Remove-Item -LiteralPath $to -Force
            }
        }
        Log "$($res.Dir): back at $($res.OldHead.Substring(0, 7)), your changed files restored"
    }
    [IO.File]::AppendAllText((Join-Path $bundle "update-history.txt"), "$undoStamp  undo of $($log.Stamp)`r`n", $Utf8)
    if (Test-Path -LiteralPath (Join-Path $backup "before-undo-$undoStamp")) {
        Log "Changes made after the update: $backup\before-undo-$undoStamp"
    }
}

# ---------------------------------------------------------------- window
function Show-UpdateWindow {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "faro update $($Manifest.Date)"
    $f.Size = New-Object System.Drawing.Size(720, 520)
    $f.StartPosition = "CenterScreen"
    $f.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $f.MinimumSize = New-Object System.Drawing.Size(600, 420)

    $info = New-Object System.Windows.Forms.Label
    $info.Location = "12,10"; $info.Size = "680,64"; $info.Anchor = "Top,Left,Right"
    $info.Text = "This update contains:`n" + (@($Manifest.Repos | ForEach-Object {
        "   $($_.Dir)  $($_.Short)  ($($_.Date))  $($_.Subject)" }) -join "`n")
    $f.Controls.Add($info)

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "faro folder on this PC:"; $lbl.Location = "12,80"; $lbl.AutoSize = $true
    $f.Controls.Add($lbl)
    $box = New-Object System.Windows.Forms.TextBox
    $box.Location = "12,100"; $box.Size = "580,24"; $box.Anchor = "Top,Left,Right"
    $box.Text = if ($Bundle) { $Bundle } else { Find-Bundle }
    $f.Controls.Add($box)
    $browse = New-Object System.Windows.Forms.Button
    $browse.Text = "Browse..."; $browse.Location = "600,99"; $browse.Size = "92,26"; $browse.Anchor = "Top,Right"
    $f.Controls.Add($browse)
    $status = New-Object System.Windows.Forms.Label
    $status.Location = "12,130"; $status.Size = "680,20"; $status.Anchor = "Top,Left,Right"
    $f.Controls.Add($status)

    $logBox = New-Object System.Windows.Forms.TextBox
    $logBox.Multiline = $true; $logBox.ReadOnly = $true; $logBox.ScrollBars = "Both"; $logBox.WordWrap = $false
    $logBox.Location = "12,156"; $logBox.Size = "680,270"; $logBox.Anchor = "Top,Bottom,Left,Right"
    $logBox.Font = New-Object System.Drawing.Font("Consolas", 9)
    $logBox.BackColor = [System.Drawing.SystemColors]::Window
    $logBox.Text = "Your own new files and your changes to existing files are kept and merged with the update.`r`n" +
        "Files you changed are copied to update-backups\ first; undo.bat there undoes the update.`r`n" +
        "`r`nClose napari and Jupyter of this folder before updating.`r`n"
    $f.Controls.Add($logBox)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = "Update"; $ok.Location = "500,436"; $ok.Size = "92,30"; $ok.Anchor = "Bottom,Right"
    $close = New-Object System.Windows.Forms.Button
    $close.Text = "Cancel"; $close.Location = "600,436"; $close.Size = "92,30"; $close.Anchor = "Bottom,Right"
    $open = New-Object System.Windows.Forms.Button
    $open.Text = "Open backup folder"; $open.Location = "12,436"; $open.Size = "150,30"; $open.Anchor = "Bottom,Left"; $open.Visible = $false
    $f.Controls.AddRange(@($ok, $close, $open))
    $f.AcceptButton = $ok
    $f.CancelButton = $close

    $check = {
        $why = Test-Bundle $box.Text
        if ($why) { $status.Text = $why; $status.ForeColor = [System.Drawing.Color]::DarkRed; $ok.Enabled = $false }
        else { $status.Text = "OK: faro bundle found"; $status.ForeColor = [System.Drawing.Color]::DarkGreen; $ok.Enabled = $true }
    }
    $box.Add_TextChanged($check)
    $browse.Add_Click({
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = "The faro folder (it contains faro-napari.bat)"
        if (Test-Path -LiteralPath $box.Text) { $dlg.SelectedPath = $box.Text }
        if ($dlg.ShowDialog($f) -eq "OK") { $box.Text = $dlg.SelectedPath }
    })
    $close.Add_Click({ $f.Close() })
    $script:BackupDir = $null
    $open.Add_Click({ if ($script:BackupDir) { Start-Process explorer.exe $script:BackupDir } })
    $ok.Add_Click({
        $target = $box.Text.Trim()
        while (($procs = Get-BundleProcesses $target).Count) {
            $names = (@($procs | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ", ")
            $a = [System.Windows.Forms.MessageBox]::Show($f,
                "Programs of this faro folder are running ($names).`nClose napari / Jupyter, then click Retry.",
                "faro update", "RetryCancel", "Warning")
            if ($a -ne "Retry") { return }
        }
        $ok.Enabled = $false; $browse.Enabled = $false; $box.ReadOnly = $true; $close.Enabled = $false
        $logBox.Clear()
        $script:LogBox = $logBox
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        try {
            $script:BackupDir = Start-Update $target
            Log ""
            Log "Done."
            $status.Text = "Updated."; $status.ForeColor = [System.Drawing.Color]::DarkGreen
            $open.Visible = $true
        } catch {
            Log ""
            Log "ERROR: $($_.Exception.Message)"
            $status.Text = "The update failed: see below. Nothing else was changed after the error."
            $status.ForeColor = [System.Drawing.Color]::DarkRed
        } finally {
            $f.Cursor = [System.Windows.Forms.Cursors]::Default
            $ok.Visible = $false; $close.Text = "Close"; $close.Enabled = $true
        }
    })
    & $check
    [void]$f.ShowDialog()
}

# ---------------------------------------------------------------- main
try {
    if ($Undo) {
        Start-UndoUpdate $Undo
        exit 0
    }
    $Manifest = Read-Json (Join-Path $Here "manifest.json")
    if ($Yes) {
        $target = if ($Bundle) { $Bundle } else { Find-Bundle }
        $why = Test-Bundle $target
        if ($why) { throw "$target`: $why" }
        $procs = Get-BundleProcesses $target
        if ($procs.Count) { throw "programs of this bundle are running: $(@($procs.ProcessName) -join ', ')" }
        [void](Start-Update $target)
        Log "Done."
    } else {
        [System.Windows.Forms.Application]::EnableVisualStyles()
        Show-UpdateWindow
    }
    exit 0
} catch {
    $msg = "$($_.Exception.Message)"
    if ($Yes -or $Undo) { Write-Host "ERROR: $msg" -ForegroundColor Red }
    else { [void][System.Windows.Forms.MessageBox]::Show("The update could not run:`n`n$msg", "faro update", "OK", "Error") }
    exit 1
}
