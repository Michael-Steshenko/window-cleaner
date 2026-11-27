$primaryDir = Join-Path $env:USERPROFILE ".claude"
$clanaDir   = Join-Path $env:USERPROFILE ".claude-clana"
$sharedFiles = @("settings.json", "settings.local.json", "CLAUDE.md", "history.jsonl", "keybindings.json")
$sharedDirs  = @("agents", "commands", "hooks", "skills", "plugins", "projects", "plans",
                 "todos", "tasks", "file-history", "session-env", "output-styles")

function Sync-ClanaLinks {
    foreach ($name in $sharedFiles) {
        $src = Join-Path $primaryDir $name
        $dst = Join-Path $clanaDir $name

        try {
            if (Test-Path -LiteralPath $dst) {
                $dstItem = Get-Item -LiteralPath $dst -Force
                if (-not $dstItem.LinkType) {
                    # Claude Code replaced the link with a real file; keep the newer copy.
                    if (-not (Test-Path -LiteralPath $src) -or
                        ($dstItem.LastWriteTimeUtc -gt (Get-Item -LiteralPath $src -Force).LastWriteTimeUtc)) {
                        Copy-Item -LiteralPath $dst -Destination $src -Force
                    }
                    Remove-Item -LiteralPath $dst -Force
                }
            }

            if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath $dst)) {
                New-Item -ItemType SymbolicLink -Path $dst -Target $src | Out-Null
            }
        } catch {
            Write-Warning "clana: failed to sync symlink for ${name}: $_"
        }
    }

    foreach ($name in $sharedDirs) {
        $src = Join-Path $primaryDir $name
        $dst = Join-Path $clanaDir $name

        try {
            if (-not (Test-Path -LiteralPath $src)) {
                New-Item -ItemType Directory -Path $src | Out-Null
            }
            if (-not (Test-Path -LiteralPath $dst)) {
                New-Item -ItemType SymbolicLink -Path $dst -Target $src | Out-Null
            } elseif (-not (Get-Item -LiteralPath $dst -Force).LinkType) {
                Write-Warning "clana: $dst is a real folder, not a link to $src; merge it manually"
            }
        } catch {
            Write-Warning "clana: failed to sync symlink for ${name}: $_"
        }
    }
}

Sync-ClanaLinks
$prev = $env:CLAUDE_CONFIG_DIR
$env:CLAUDE_CONFIG_DIR = $clanaDir
try {
    & (Join-Path $env:USERPROFILE ".local\bin\claude.exe") @args
} finally {
    if ($null -eq $prev) {
        Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue
    } else {
        $env:CLAUDE_CONFIG_DIR = $prev
    }
    Sync-ClanaLinks
}
