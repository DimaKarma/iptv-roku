# NOTE: this file is a SOURCE LINTER, not a behavioural test. Every assertion is a grep
# (regex or byte scan) over the text of the .brs / .xml / manifest sources. It cannot go
# red for wrong behaviour, only for the text changing; there is no BrightScript runtime on
# this machine. A green run means "the source still says what the 1.1.0 plan expects".
# Pester 3.4 syntax (Should Be / Should Match) on purpose.

$projectRoot = Split-Path -Parent $PSScriptRoot
$taskBrs = Join-Path $projectRoot 'components\tasks\PlaylistTask.brs'
$taskXml = Join-Path $projectRoot 'components\tasks\PlaylistTask.xml'
$searchXml = Join-Path $projectRoot 'components\SearchScreen.xml'
$searchBrs = Join-Path $projectRoot 'components\SearchScreen.brs'
$translit = Join-Path $projectRoot 'source\Translit.brs'
$settingsBrs = Join-Path $projectRoot 'components\SettingsScreen.brs'
$playerBrs = Join-Path $projectRoot 'components\PlayerScreen.brs'
$channelsBrs = Join-Path $projectRoot 'components\ChannelsScreen.brs'
$mainBrs = Join-Path $projectRoot 'components\MainScene.brs'
$cardBrs = Join-Path $projectRoot 'components\ChannelCard.brs'
$storeBrs = Join-Path $projectRoot 'source\ChannelStore.brs'
$entryBrs = Join-Path $projectRoot 'source\main.brs'

# Source text with the BrightScript comments removed, so a comment that names a function
# cannot satisfy or break a test that is about the code.
function Get-BrsCode([string]$text) {
    return ((($text -split "`n") | ForEach-Object { ($_ -split "'")[0] }) -join "`n")
}
function Get-BrsBody([string]$text, [string]$signature) {
    return [regex]::Match($text, '(?s)' + $signature + '.*?\r?\nend (sub|function)').Value
}
# name -> body of every sub/function in (comment-stripped) code
function Get-BrsSubBodies([string]$text) {
    $map = @{}
    foreach ($x in [regex]::Matches($text, '(?ms)^(sub|function)\s+(\w+)\(.*?^end (sub|function)')) { $map[$x.Groups[2].Value] = $x.Value }
    return $map
}
# one value of the playerLimits() literal in PlayerScreen.brs, as written
function Get-PlayerLimit([string]$name) {
    $src = Get-Content -Raw $playerBrs
    $fn = [regex]::Match($src, '(?s)function playerLimits\(\) as object.*?\r?\nend function').Value
    return [regex]::Match($fn, '(?m)^\s*' + $name + ':\s*(.+?),?\s*$').Groups[1].Value
}

Describe 'PlaylistTask contract (W1-2, W1-9)' {
    It 'checks the MAIN parse for at least one channel BEFORE merging extras' {
        $src = Get-Content -Raw $taskBrs
        $iCheck = $src.IndexOf('parsed.channels.Count() < 1')
        $iExtras = $src.IndexOf('extras = m.top.extraPlaylists')
        $iCheck | Should BeGreaterThan 0
        $iExtras | Should BeGreaterThan 0
        ($iCheck -lt $iExtras) | Should Be $true
        # and it takes the cache-fallback path rather than writing anything
        $src | Should Match '(?s)parsed\.channels\.Count\(\) < 1.*?fallbackToCache\(.*?return\s+end if'
    }

    It 'sets status = error on the 304 path when the cache cannot be loaded' {
        $src = Get-Content -Raw $taskBrs
        $branch = [regex]::Match($src, '(?s)else if respCode = 304(.*?)\r?\n    else\r?\n').Groups[1].Value
        $branch | Should Not BeNullOrEmpty
        $branch | Should Match 'if not loadFromCache\("ok"\)'
        $branch | Should Match 'm\.top\.status = "error"'
        $branch | Should Match 'm\.top\.error = '
    }

    It 'falls back to the cached channels of an extra category that failed' {
        $src = Get-Content -Raw $taskBrs
        # inside runPlaylist itself: loadFromCache has its own readCachedResult call
        $run = [regex]::Match($src, '(?s)sub runPlaylist\(\).*?\r?\nend sub').Value
        $run | Should Not BeNullOrEmpty
        $run | Should Match 'cached = readCachedResult\(\)'
        $run | Should Match 'if cch\.group = exCat'
    }

    It 'builds categories in one function and the skeletons before it' {
        $src = Get-Content -Raw $taskBrs
        ([regex]::Matches($src, 'function BuildCategoryList\(')).Count | Should Be 1
        $src | Should Match '(?s)AddSkeletons\(parsed\.channels\)\s+built = BuildCategoryList\(parsed\.channels\)'
    }
}

Describe 'Registry seed trigger (W1-3)' {
    It 'RestoreStoreIfEmpty reads GetKeyList' {
        $store = Get-Content -Raw (Join-Path $projectRoot 'source\ChannelStore.brs')
        $body = [regex]::Match($store, '(?s)sub RestoreStoreIfEmpty\(\).*?end sub').Value
        $body | Should Not BeNullOrEmpty
        $body | Should Match 'sec\.GetKeyList\(\)'
    }
}

Describe 'SettingsScreen (W1-1, Diagnostics)' {
    It 'contains no roFileSystem (rule 20: the deletion moved to PlaylistTask)' {
        $src = Get-Content -Raw $settingsBrs
        $src.Length -gt 1000 | Should Be $true     # positive control: the file was read
        $src | Should Not Match 'roFileSystem'
    }

    It 'dispatches the rows by action, never by a literal row number' {
        $src = Get-Content -Raw $settingsBrs
        $dispatch = [regex]::Match($src, '(?s)sub onItemSelected\(\).*?end sub').Value
        $dispatch | Should Not BeNullOrEmpty
        $dispatch | Should Match 'actionAt\('
        ($dispatch -match 'idx\s*=\s*\d') | Should Be $false
        $src | Should Match 'm\.settingsActions\.Push\(action\)'
    }

    It 'makes Diagnostics the LAST row' {
        $src = Get-Content -Raw $settingsBrs
        $build = [regex]::Match($src, '(?s)sub buildList\(\).*?end sub').Value
        $items = [regex]::Matches($build, 'addItem\(content, "([^"]+)", "([^"]+)"\)')
        $items.Count -ge 6 | Should Be $true
        $items[$items.Count - 1].Groups[2].Value | Should Be 'diagnostics'
    }

    It 'creates the Diagnostics screen by string, only on selection' {
        $src = Get-Content -Raw $settingsBrs
        $src | Should Match 'CreateObject\("roSGNode", "DiagnosticsScreen"\)'
        $init = [regex]::Match($src, '(?s)sub init\(\).*?\r?\nend sub').Value
        $init | Should Not Match 'DiagnosticsScreen'
        foreach ($f in Get-ChildItem -Path (Join-Path $projectRoot 'components') -Filter *.xml -Recurse) {
            (Get-Content -Raw $f.FullName) | Should Not Match '<\s*DiagnosticsScreen\b'
        }
    }
}

Describe 'Translit and Search wiring (S1)' {
    It 'is included by both PlaylistTask.xml and SearchScreen.xml' {
        (Get-Content -Raw $taskXml) | Should Match 'pkg:/source/Translit\.brs'
        (Get-Content -Raw $searchXml) | Should Match 'pkg:/source/Translit\.brs'
    }

    It 'Translit.brs contains no byte above 0x7F (no Cyrillic in the tree)' {
        $bytes = [System.IO.File]::ReadAllBytes($translit)
        $bytes.Length -gt 500 | Should Be $true    # positive control: the file was read
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should Be 0
    }

    It 'defines NameSkeleton and builds the table from code points' {
        $src = Get-Content -Raw $translit
        $src | Should Match 'function NameSkeleton\(s as dynamic\) as string'
        $src | Should Match '&h410'
        $src | Should Match '&h430'
    }

    It 'the search field is not a stock Button; the result grid has 3 columns and the hint line exists' {
        $xml = Get-Content -Raw $searchXml
        $xml | Should Not Match '<Button\b'
        $xml | Should Not Match 'id="keyboardHint"'
        $xml | Should Match 'id="hintLabel"'
        $xml | Should Match 'numColumns="3"'
        $xml | Should Not Match 'numColumns="5"'
    }
}

Describe 'No static MiniKeyboard / DynamicCustomKeyboard (rule 8 probe only)' {
    It 'no component XML declares them as a child' {
        $files = @(Get-ChildItem -Path (Join-Path $projectRoot 'components') -Filter *.xml -Recurse)
        $files.Count -ge 10 | Should Be $true      # positive control
        foreach ($f in $files) {
            (Get-Content -Raw $f.FullName) | Should Not Match '<\s*(MiniKeyboard|DynamicCustomKeyboard)\b'
        }
    }
}

Describe 'Player timers (W1-7, W1-8) and focus order (W1-6)' {
    It 'arm and disarm are named subs called from the places the plan lists' {
        $src = Get-Content -Raw $playerBrs
        foreach ($name in 'armStallWatchdog', 'disarmStallWatchdog', 'armRecentTimer', 'disarmRecentTimer') {
            ([regex]::Matches($src, "sub $name\(")).Count | Should Be 1
        }
        # playIndex arms the STALL_NEW watchdog and re-arms nothing else
        $play = [regex]::Match($src, '(?s)sub playIndex\(idx as integer\).*?\r?\nend sub').Value
        $play | Should Match 'armStallWatchdog\(m\.lim\.STALL_NEW\)'
        $play | Should Match 'disarmRecentTimer\(\)'
        $play | Should Not Match 'PushRecent'
        # playing disarms the watchdog and arms the recent timer; buffering after playing re-arms at STALL_REBUFFER
        $state = [regex]::Match($src, '(?s)sub onVideoStateChange\(\).*?\r?\nend sub').Value
        $state | Should Match 'if m\.hasPlayed then armStallWatchdog\(m\.lim\.STALL_REBUFFER\)'
        $state | Should Match '(?s)state = "playing".*?disarmStallWatchdog\(\).*?armRecentTimer\(\)'
        $state | Should Match 'state = "finished"'
        # exit stops both
        $exit = [regex]::Match($src, '(?s)sub exitPlayer\(\).*?\r?\nend sub').Value
        $exit | Should Match 'disarmStallWatchdog\(\)'
        $exit | Should Match 'disarmRecentTimer\(\)'
        # the fire handler checks active and its deadline, stops the video, then raises an incident
        $src | Should Match '(?s)sub onStallTimeout\(\)\s+if not m\.active then return\s+if m\.stallDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.stallDeadline - 0\.25\s+rearmUntil\(m\.stallTimer, m\.stallDeadline\)\s+return\s+end if\s+m\.video\.control = "stop"\s+onIncident\("stall"\)'
        # the dialog stops the watchdog
        $dlg = [regex]::Match($src, '(?s)sub showErrorDialog\(reason as string\).*?\r?\nend sub').Value
        $dlg | Should Match 'disarmStallWatchdog\(\)'
    }

    It 'closeZapper runs BEFORE the error list takes focus' {
        $src = Get-Content -Raw $playerBrs
        $dlg = [regex]::Match($src, '(?s)sub showErrorDialog\(reason as string\).*?\r?\nend sub').Value
        # comments stripped: the explanation in the sub also names closeZapper()
        $code = (($dlg -split "`n") | ForEach-Object { ($_ -split "'")[0] }) -join "`n"
        $iClose = $code.IndexOf('closeZapper()')
        $iFocus = $code.IndexOf('m.errorOptions.setFocus(true)')
        $iClose | Should BeGreaterThan 0
        $iFocus | Should BeGreaterThan 0
        ($iClose -lt $iFocus) | Should Be $true
    }

    It 'acts on an OK release only when the press was seen here (ChannelsScreen, PlayerScreen)' {
        foreach ($name in 'ChannelsScreen', 'PlayerScreen') {
            $src = Get-Content -Raw (Join-Path $projectRoot "components\$name.brs")
            $src | Should Match 'm\.okArmed = true'
            $src | Should Match 'm\.okArmed and '
            $src | Should Match 'm\.okArmed = false'
        }
    }
}

Describe 'Player inactive guard (error dialog Back must not favourite the dead channel)' {
    It 'onOkLongPress returns before ToggleFavorite unless the player is active and no overlay is open' {
        $src = Get-Content -Raw $playerBrs
        $body = [regex]::Match($src, '(?s)sub onOkLongPress\(\).*?\r?\nend sub').Value
        $body | Should Not BeNullOrEmpty
        $iGuard = $body.IndexOf('if m.active <> true or m.errorDialog.visible or m.zapperPanel.visible then return')
        $iToggle = $body.IndexOf('ToggleFavorite(')
        $iGuard | Should BeGreaterThan 0
        $iToggle | Should BeGreaterThan 0
        ($iGuard -lt $iToggle) | Should Be $true
    }

    It 'onKeyEvent does not arm okTimer on an OK press while the player is not active' {
        $src = Get-Content -Raw $playerBrs
        $iGuard = $src.IndexOf('if m.active <> true then return true')
        $iArm = $src.IndexOf('m.okArmed = true')
        $iGuard | Should BeGreaterThan 0
        $iArm | Should BeGreaterThan 0
        ($iGuard -lt $iArm) | Should Be $true
        # the guard sits inside onKeyEvent, not in some earlier sub
        $iKey = $src.IndexOf('function onKeyEvent(')
        ($iKey -lt $iGuard) | Should Be $true
    }

    It 'm.active is set true in playIndex (retry and zap go through it) and false in exitPlayer' {
        $src = Get-Content -Raw $playerBrs
        $play = [regex]::Match($src, '(?s)sub playIndex\(idx as integer\).*?\r?\nend sub').Value
        $exit = [regex]::Match($src, '(?s)sub exitPlayer\(\).*?\r?\nend sub').Value
        $play | Should Match 'm\.active = true'
        $exit | Should Match 'm\.active = false'
    }
}

Describe 'Version (manifest and About agree)' {
    It 'the manifest triple equals the About appVersion literal' {
        $manifest = Get-Content -Raw (Join-Path $projectRoot 'manifest')
        $major = [regex]::Match($manifest, '(?m)^major_version=(\d+)\s*$').Groups[1].Value
        $minor = [regex]::Match($manifest, '(?m)^minor_version=(\d+)\s*$').Groups[1].Value
        $build = [regex]::Match($manifest, '(?m)^build_version=(\d+)\s*$').Groups[1].Value
        # positive control: all three parts were read, so an empty read cannot match an empty read
        $major | Should Match '^\d+$'
        $minor | Should Match '^\d+$'
        $build | Should Match '^\d+$'
        $about = Get-Content -Raw $settingsBrs
        $shown = [regex]::Match($about, '(?m)^\s*appVersion = "(\d+\.\d+\.\d+)"\s*$').Groups[1].Value
        $shown | Should Match '^\d+\.\d+\.\d+$'
        $shown | Should Be ($major + '.' + $minor + '.' + $build)
    }
}

Describe 'Audit fixes B2 (skeleton cache, finished guard, OK timer, diag hide)' {
    It 'Translit caches the Cyrillic table on m.skTbl' {
        $src = Get-Content -Raw $translit
        $src | Should Match 'if m\.skTbl = invalid then m\.skTbl = skCyrillicTable\(\)'
        $src | Should Match 'tbl = m\.skTbl'
    }

    It 'PlaylistTask prints the skeleton timing' {
        $src = Get-Content -Raw $taskBrs
        $src | Should Match 'skeletons ms='
    }

    It 'the finished branch of onVideoStateChange consults m.hasPlayed' {
        $src = Get-Content -Raw $playerBrs
        $fin = [regex]::Match($src, '(?s)else if state = "finished"(.*?)\r?\n    end if').Groups[1].Value
        $fin | Should Not BeNullOrEmpty
        $fin | Should Match 'if not m\.hasPlayed then return'
    }

    It 'showErrorDialog openZapper and exitPlayer stop okTimer and clear okArmed' {
        $src = Get-Content -Raw $playerBrs
        foreach ($sig in 'sub showErrorDialog\(reason as string\)', 'sub openZapper\(\)', 'sub exitPlayer\(\)') {
            $body = [regex]::Match($src, "(?s)$sig.*?\r?\nend sub").Value
            $body | Should Not BeNullOrEmpty
            $body | Should Match 'm\.okTimer\.control = "stop"'
            $body | Should Match 'm\.okArmed = false'
        }
    }

    It 'SettingsScreen hides m.diag when the screen is shown' {
        $src = Get-Content -Raw $settingsBrs
        $body = [regex]::Match($src, '(?s)sub onVisibleChange\(\).*?\r?\nend sub').Value
        $body | Should Match 'if m\.diag <> invalid then m\.diag\.visible = false'
    }
}

Describe 'Palette contract (teal and signal-orange recolour)' {
    $themeFile = Join-Path $projectRoot 'source\Theme.brs'
    $manifestFile = Join-Path $projectRoot 'manifest'
    $oldLiterals = @('0E1310', '18211C', '212C26', '2A362F', '4FB03A', '74D45B', '08130A',
        'ECF2EE', '8A968E', 'D9584F', '57C140', '5FD345',
        '2F6E4E', '3C6E86', '6E7D3A', '7A5C3E', '4E6E6E', '5B4E7A', '6E3E4E', '3E7A66')

    It 'Theme.brs carries the eleven new palette values and the colorInfo key' {
        $src = Get-Content -Raw $themeFile
        $expected = [ordered]@{
            colorBg = '020B13'; colorSurface = '062230'; colorSurfaceHi = '0E3442'
            colorLine = '1D4551'; colorFocus = 'D5401A'; colorFocusBright = 'FF5A2B'
            colorOnAccent = 'FFFFFF'; colorInfo = '60BBD2'; colorText = 'DCE9EE'
            colorTextDim = '86A6B1'; colorError = 'FBA60B'
        }
        foreach ($k in $expected.Keys) {
            $src | Should Match ('(?m)^\s*' + $k + ':\s*"0x' + $expected[$k] + 'FF",')
        }
    }

    It 'no file under components or Theme.brs still contains an old palette literal' {
        $files = @(Get-ChildItem -Path (Join-Path $projectRoot 'components') -Recurse -Include *.xml, *.brs) + @(Get-Item $themeFile)
        $files.Count | Should BeGreaterThan 10
        $hits = @()
        foreach ($f in $files) {
            $txt = Get-Content -Raw $f.FullName
            foreach ($lit in $oldLiterals) {
                if ($txt.IndexOf($lit, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += ($f.Name + ' ' + $lit) }
            }
        }
        ($hits -join '; ') | Should Be ''
    }

    It 'every focusBitmapBlendColor is one of the two new blend values' {
        $n = 0
        foreach ($f in Get-ChildItem -Path (Join-Path $projectRoot 'components') -Recurse -Include *.xml) {
            $txt = Get-Content -Raw $f.FullName
            foreach ($m in [regex]::Matches($txt, 'focusBitmapBlendColor="([^"]*)"')) {
                $n++
                ($m.Groups[1].Value -eq '0xEB461DFF' -or $m.Groups[1].Value -eq '0xFF4D1FFF') | Should Be $true
            }
        }
        $n | Should BeGreaterThan 5
    }

    It 'manifest splash_color is the new background' {
        (Get-Content -Raw $manifestFile) | Should Match '(?m)^splash_color=#020B13\s*$'
    }
}

Describe 'Resume last channel (1.2.0)' {
    It 'writes the resume channel from exactly one place: onRecentTimer, with m.recentName' {
        $files = @(Get-ChildItem -Path (Join-Path $projectRoot 'components') -Filter *.brs -Recurse)
        $files.Count -ge 10 | Should Be $true      # positive control: the sources were read
        $calls = @()
        foreach ($f in $files) {
            $code = Get-BrsCode (Get-Content -Raw $f.FullName)
            foreach ($m in [regex]::Matches($code, 'SaveLastChannel\(([^)]*)\)')) {
                $calls += ($f.Name + '|' + $m.Groups[1].Value.Trim())
            }
        }
        @($calls).Count | Should Be 1
        $calls[0] | Should Be 'PlayerScreen.brs|m.recentName'
        $timer = Get-BrsCode (Get-BrsBody (Get-Content -Raw $playerBrs) 'sub onRecentTimer\(\)')
        $timer | Should Match 'SaveLastChannel\(m\.recentName\)'
    }

    It 'playIndex clears the resume channel inside its IsAdultGroup branch, and only there' {
        $play = Get-BrsCode (Get-BrsBody (Get-Content -Raw $playerBrs) 'sub playIndex\(idx as integer\)')
        $play | Should Not BeNullOrEmpty
        $branch = [regex]::Match($play, '(?s)if IsAdultGroup\(channel\.group\)(.*?)\r?\n\s*else\b').Groups[1].Value
        $branch | Should Match 'ClearLastChannel\(\)'
        ([regex]::Matches($play, 'ClearLastChannel\(\)')).Count | Should Be 1
    }

    It 'PurgeAdultFromRecents clears a stored adult name before its early return' {
        $store = Get-Content -Raw $storeBrs
        $body = Get-BrsCode (Get-BrsBody $store 'function PurgeAdultFromRecents\(channels as object\) as integer')
        $body | Should Not BeNullOrEmpty
        $iClear = $body.IndexOf('ClearLastChannel()')
        $early = [regex]::Match($body, 'recents\.Count\(\)\s*=\s*0\s+then\s+return')
        $early.Success | Should Be $true
        $iClear | Should BeGreaterThan 0
        ($iClear -lt $early.Index) | Should Be $true
    }

    It 'onPlaylistChange only computes: no playRequest in it or in computeResume' {
        $src = Get-Content -Raw $channelsBrs
        $change = Get-BrsCode (Get-BrsBody $src 'sub onPlaylistChange\(\)')
        $compute = Get-BrsCode (Get-BrsBody $src 'sub computeResume\(\)')
        $change.Length -gt 300 | Should Be $true      # positive controls: both bodies were found
        $compute.Length -gt 200 | Should Be $true
        $change | Should Not Match 'playRequest'
        $compute | Should Not Match 'playRequest'
    }

    It 'MainScene toggles resumeCommand after showChannels( and only under m.launchLoad' {
        $src = Get-Content -Raw $mainBrs
        $status = Get-BrsCode (Get-BrsBody $src 'sub onPlaylistStatus\(\)')
        $iShow = [regex]::Match($status, 'showChannels\(').Index
        $iToggle = [regex]::Match($status, 'resumeCommand\s*=\s*not').Index
        $iShow | Should BeGreaterThan 0
        $iToggle | Should BeGreaterThan 0
        ($iShow -lt $iToggle) | Should Be $true
        $status | Should Match '(?s)if m\.launchLoad\s+m\.launchLoad = false\s+m\.channelsScreen\.resumeCommand = not'
        ([regex]::Matches((Get-BrsCode $src), 'resumeCommand = not')).Count | Should Be 1
        # every load started from Settings clears the flag first, before any of them starts
        $act = Get-BrsCode (Get-BrsBody $src 'sub onSettingsAction\(\)')
        $iClear = $act.IndexOf('m.launchLoad = false')
        $iFirstLoad = $act.IndexOf('startPlaylistLoad(')
        $iClear | Should BeGreaterThan 0
        $iFirstLoad | Should BeGreaterThan 0
        ($iClear -lt $iFirstLoad) | Should Be $true
    }

    It 'onResumeCommand gates the indexed entry on IsAdultGroup between the lookup and playRequest' {
        $body = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub onResumeCommand\(\)')
        $body.Length -gt 300 | Should Be $true
        $iLookup = [regex]::Match($body, '\.name\s*=\s*r\.name').Index
        $iGate = [regex]::Match($body, 'IsAdultGroup\(\s*ch\.group\s*\)').Index
        $iPlay = $body.IndexOf('m.top.playRequest')
        $iLookup | Should BeGreaterThan 0
        $iGate | Should BeGreaterThan 0
        $iPlay | Should BeGreaterThan 0
        ($iLookup -lt $iGate) | Should Be $true
        ($iGate -lt $iPlay) | Should Be $true
        ([regex]::Matches($body, 'playRequest')).Count | Should Be 1
    }

    It 'computes resume only when the adult count is above zero (fail closed)' {
        $src = Get-Content -Raw $channelsBrs
        $change = Get-BrsCode (Get-BrsBody $src 'sub onPlaylistChange\(\)')
        $change | Should Match 'adultCount = PurgeAdultFromRecents\('
        $change | Should Match '(?s)if adultCount < 1\s+ClearLastChannel\(\)\s.*?disabled: adult classifier matched 0.*?\r?\n\s*else\s+computeResume\(\)'
        ([regex]::Matches($change, 'computeResume\(\)')).Count | Should Be 1
    }

    It 'the Settings row sits before Diagnostics, which is the last addItem' {
        $src = Get-Content -Raw $settingsBrs
        $build = Get-BrsCode (Get-BrsBody $src 'sub buildList\(\)')
        $actions = @([regex]::Matches($build, 'addItem\(content,.*,\s*"([a-z]+)"\)') | ForEach-Object { $_.Groups[1].Value })
        $actions[$actions.Count - 1] | Should Be 'diagnostics'
        $iResume = $build.IndexOf('"resume")')
        $iDiag = $build.IndexOf('"diagnostics")')
        $iResume | Should BeGreaterThan 0
        ($iResume -lt $iDiag) | Should Be $true
        $src | Should Match 'Resume last channel: On'
        $src | Should Match 'Resume last channel: Off'
    }
}

Describe 'Recent grid lag (1.2.0)' {
    It 'ChannelCard no longer reads the guide or observes epgReady' {
        $src = Get-Content -Raw $cardBrs
        $src.Length -gt 500 | Should Be $true          # positive control: the file was read
        $src | Should Match 'm\.global\.theme'
        $src | Should Not Match 'm\.global\.epg'
        $src | Should Not Match 'EpgFind'
        $src | Should Not Match 'epgReady'
    }

    It 'ChannelsScreen reads playlistResult once into m.res and times the build' {
        $src = Get-BrsCode (Get-Content -Raw $channelsBrs)
        ([regex]::Matches($src, 'm\.top\.playlistResult')).Count | Should Be 1
        $src | Should Match 'm\.res = res'
        $src | Should Match '\[GRID\] build idx='
        # the guide is read once per build, not once per card
        $build = Get-BrsBody $src 'function buildGridForCategory\(idx as integer\) as object'
        ([regex]::Matches($build, 'm\.global\.epg')).Count | Should Be 1
    }

    It 'ChannelContent declares epgNow' {
        (Get-Content -Raw (Join-Path $projectRoot 'components\ChannelContent.xml')) | Should Match '<field id="epgNow" type="string" />'
    }
}

Describe 'Resume and grid refresh hardening (1.2.0 audit round)' {
    It 'ChannelsScreen init attaches no global observer; onPlaylistChange attaches them once, guarded' {
        $src = Get-Content -Raw $channelsBrs
        $init = Get-BrsCode (Get-BrsBody $src 'sub init\(\)')
        $init.Length -gt 500 | Should Be $true         # positive control: the body was found
        $init | Should Not Match 'm\.global\.observeField'
        $change = Get-BrsCode (Get-BrsBody $src 'sub onPlaylistChange\(\)')
        $change | Should Match '(?s)if not m\.globalObserved\s+m\.globalObserved = true\s+m\.global\.observeField\("epgReady", "onEpgReady"\)\s+m\.global\.observeField\("nowSec", "onNowTick"\)'
    }

    It 'refreshGridEpg reads the guide once, outside the node loop, and prints its cost' {
        $body = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub refreshGridEpg\(key as string\)')
        $body.Length -gt 200 | Should Be $true
        ([regex]::Matches($body, 'm\.global\.epg')).Count | Should Be 1
        $iRead = $body.IndexOf('m.global.epg')
        $iLoop = $body.IndexOf('for i = 0')
        $iRead | Should BeGreaterThan 0
        $iLoop | Should BeGreaterThan 0
        ($iRead -lt $iLoop) | Should Be $true
        $body | Should Match '\[GRID\] epg refresh key='
    }

    It 'onEpgReady refreshes only the shown grid and marks the others stale' {
        $body = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub onEpgReady\(\)')
        $body.Length -gt 150 | Should Be $true
        $body | Should Not Match 'getChild\('
        $body | Should Match 'm\.gridStamp\[key\]\s*=\s*0'
        ([regex]::Matches($body, 'refreshGridEpg\(')).Count | Should Be 1
    }

    It 'a stale cached grid is refreshed when shown, and the tick works only while visible' {
        $src = Get-Content -Raw $channelsBrs
        $show = Get-BrsCode (Get-BrsBody $src 'sub updateGridForCategory\(idx as integer\)')
        $show | Should Match 'if not isFreshStamp\(key\) then refreshGridEpg\(key\)'
        $fresh = Get-BrsCode (Get-BrsBody $src 'function isFreshStamp\(key as string\) as boolean')
        $fresh | Should Match '<=\s*300\b'
        $tick = Get-BrsCode (Get-BrsBody $src 'sub onNowTick\(\)')
        $iVis = [regex]::Match($tick, 'if not m\.top\.visible then return').Index
        $iRef = $tick.IndexOf('refreshGridEpg(')
        $tick | Should Match 'if not m\.top\.visible then return'
        $iRef | Should BeGreaterThan 0
        ($iVis -lt $iRef) | Should Be $true
    }

    It 'resume is computed only for the launch load: spent flag set in onResumeCommand, honoured by computeResume' {
        $src = Get-Content -Raw $channelsBrs
        $cmd = Get-BrsCode (Get-BrsBody $src 'sub onResumeCommand\(\)')
        $cmd | Should Match 'm\.resumeSpent = true'
        $cmd.IndexOf('m.resumeSpent = true') | Should BeLessThan $cmd.IndexOf('flushPendingGrid()')
        $compute = Get-BrsCode (Get-BrsBody $src 'sub computeResume\(\)')
        $compute | Should Match 'if m\.resumeSpent then return'
    }

    It 'computeResume refuses and clears when ANY channel of that name is in the adult group' {
        $compute = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub computeResume\(\)')
        $compute | Should Match '(?s)for each c in m\.res\.channels\s+if c\.name = name and IsAdultGroup\(c\.group\)\s+ClearLastChannel\(\)\s+return'
    }

    It 'ClearLastChannel falls back to blanking the value when Delete or Flush fails' {
        $body = Get-BrsCode (Get-BrsBody (Get-Content -Raw $storeBrs) 'sub ClearLastChannel\(\)')
        $body.Length -gt 200 | Should Be $true
        $iDel = $body.IndexOf('.Delete("lastChannel")')
        $iBlank = $body.IndexOf('.Write("lastChannel", "")')
        $iFail = $body.IndexOf('[RESUME] clear failed')
        $iDel | Should BeGreaterThan 0
        ($iDel -lt $iBlank) | Should Be $true
        ($iBlank -lt $iFail) | Should Be $true
    }

    It 'm.byName is case-sensitive before it is filled' {
        $change = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub onPlaylistChange\(\)')
        $iMode = $change.IndexOf('m.byName.SetModeCaseSensitive()')
        $iFill = $change.IndexOf('m.byName[')
        $iMode | Should BeGreaterThan 0
        $iFill | Should BeGreaterThan 0
        ($iMode -lt $iFill) | Should Be $true
    }

    It 'toggleResume re-asserts list focus and shows the info of the row it toggled' {
        $src = Get-Content -Raw $settingsBrs
        $body = Get-BrsCode (Get-BrsBody $src 'sub toggleResume\(\)')
        $body.Length -gt 150 | Should Be $true
        $iJump = $body.IndexOf('jumpToItem')
        $iFocus = $body.IndexOf('m.settingsList.setFocus(true)')
        $iInfo = $body.IndexOf('updateInfo()')
        $iJump | Should BeGreaterThan 0
        ($iJump -lt $iFocus) | Should Be $true
        $body | Should Match 'm\.forceInfoRow = row'
        ($iFocus -lt $iInfo) | Should Be $true
        (Get-BrsCode (Get-BrsBody $src 'sub updateInfo\(\)')) | Should Match 'idx = m\.forceInfoRow'
    }
}

Describe 'Search S2: own keyboard (1.3.0)' {
    It 'SearchScreen declares no stock Keyboard node and keeps none of the old keyboard plumbing' {
        $xml = Get-Content -Raw $searchXml
        $xml.Length -gt 1500 | Should Be $true          # positive control: the file was read
        $xml | Should Not Match '<\s*Keyboard\b'
        $xml | Should Not Match 'id="keyboardBg"'
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $code | Should Not Match 'openKeyboard|closeKeyboard|m\.keyboard\b|CenterKeyboard'
    }

    It 'SearchScreen sources contain no byte above 0x7F' {
        # positive control: the detector must catch a high byte (e-acute is 2 bytes in UTF-8)
        $ctl = [System.Text.Encoding]::UTF8.GetBytes('caf' + [char]0xE9)
        @($ctl | Where-Object { $_ -gt 127 }).Count | Should Be 2
        foreach ($f in $searchBrs, $searchXml) {
            $bytes = [System.IO.File]::ReadAllBytes($f)
            $bytes.Length -gt 1500 | Should Be $true    # positive control: the file was read
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should Be 0
        }
    }

    It 'the Russian table is exactly U+0430..U+044F plus U+0451, built with Chr' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $body = Get-BrsBody $code 'function buildLayouts\(\) as object'
        $body.Length -gt 400 | Should Be $true
        $set = @()
        foreach ($m in [regex]::Matches($body, 'for cp = &h([0-9A-Fa-f]+) to &h([0-9A-Fa-f]+)\s+ru\.Push\(Chr\(cp\)\)')) {
            $set += [Convert]::ToInt32($m.Groups[1].Value, 16)..[Convert]::ToInt32($m.Groups[2].Value, 16)
        }
        foreach ($m in [regex]::Matches($body, 'ru\.Push\(Chr\(&h([0-9A-Fa-f]+)\)\)')) {
            $set += [Convert]::ToInt32($m.Groups[1].Value, 16)
        }
        $expected = @(0x430..0x44F) + @(0x451)
        $expected.Count | Should Be 33                  # positive control for the expected set
        (($set | Sort-Object) -join ',') | Should Be (($expected | Sort-Object) -join ',')
        # no other hex literal anywhere in the file (a stray one would hide an extra letter)
        ([regex]::Matches($code, '&h[0-9A-Fa-f]+')).Count | Should Be 5
    }

    It 'OK on a key acts on PRESS and its release is swallowed only when armed here' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $keys = Get-BrsBody $code 'function onKeysKey\(key as string\) as boolean'
        $keys | Should Match '(?s)key = "OK"\s+m\.okArmed = true\s+activateKey\(\)'
        $ev = Get-BrsBody $code 'function onKeyEvent\(key as string, press as boolean\) as boolean'
        $ev | Should Match '(?s)if key = "OK" and not press\s+if m\.okArmed\s+m\.okArmed = false\s+return true\s+end if\s+return false'
        $ev | Should Match 'if not press then return false'
    }

    It 'okArmed is cleared in focusGrid, focusKeyboard and onVisibleChange' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        foreach ($sig in 'sub focusGrid\(\)', 'sub focusKeyboard\(\)', 'sub onVisibleChange\(\)') {
            $body = Get-BrsBody $code $sig
            $body.Length -gt 60 | Should Be $true
            $body | Should Match 'm\.okArmed = false'
        }
    }

    It 'Right at the edge stops the timer and searches BEFORE moving, and moves only if there are items' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $go = Get-BrsBody $code 'sub goToResults\(\)'
        $go.Length -gt 80 | Should Be $true
        $iStop = $go.IndexOf('m.searchTimer.control = "stop"')
        $iSearch = $go.IndexOf('performSearch()')
        $iMove = $go.IndexOf('focusGrid()')
        $iStop | Should BeGreaterThan -1
        ($iStop -lt $iSearch) | Should Be $true
        ($iSearch -lt $iMove) | Should Be $true
        $go | Should Match 'if hasItems\(\) then focusGrid\(\)'
        $keys = Get-BrsBody $code 'function onKeysKey\(key as string\) as boolean'
        $keys | Should Match '(?s)key = "right"\s+c = findCol\(m\.kr, m\.kc, 1\)\s+if c >= 0\s+setCursor\(m\.kr, c\)\s+else\s+goToResults\(\)'
    }

    It 'Delete uses Mid, never Left, and nothing upper-cases the query; * deletes on the keyboard' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $del = Get-BrsBody $code 'sub deleteChar\(\)'
        $del | Should Match 'Mid\(q, 1, Len\(q\) - 1\)'
        $del | Should Not Match '\bLeft\('
        $code | Should Not Match 'UCase'
        $keys = Get-BrsBody $code 'function onKeysKey\(key as string\) as boolean'
        $keys | Should Match '(?s)key = "options"\s+deleteChar\(\)'
    }

    It 'Up and Down wrap between row 0 and row 6; Left at the first column does nothing' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $mv = Get-BrsBody $code 'sub moveVertical\(delta as integer\)'
        $mv | Should Match 'if r < 0 then r = 6'
        $mv | Should Match 'if r > 6 then r = 0'
        $keys = Get-BrsBody $code 'function onKeysKey\(key as string\) as boolean'
        $keys | Should Match '(?s)key = "left"\s+c = findCol\(m\.kr, m\.kc, -1\)\s+if c >= 0 then setCursor\(m\.kr, c\)\s+handled = true'
    }

    It 'grid: Back and Left from column 0 return to the keyboard, Up from the first row does nothing' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $g = Get-BrsBody $code 'function onGridKey\(key as string\) as boolean'
        $g | Should Match '(?s)key = "back"\s+focusKeyboard\(\)'
        $g | Should Match '(?s)key = "left"\s+if m\.channelGrid\.itemFocused mod m\.gridCols = 0\s+focusKeyboard\(\)'
        $g | Should Match 'key = "up"\s+if m\.channelGrid\.itemFocused < m\.gridCols then handled = true'
        $g | Should Not Match 'focusField'
    }

    It 'the keyboard geometry is 96x64 cells, step 104 x 72, from x=96 y=140; the grid starts at x=760' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $init = Get-BrsBody $code 'sub init\(\)'
        $init | Should Match 'x = 96 \+ col \* 104'
        $init | Should Match 'y = 140 \+ r \* 72'
        $init | Should Match '(?s)bg\.width = 96\s+bg\.height = 64'
        (Get-Content -Raw $searchXml) | Should Match '(?s)id="channelGrid"\s+translation="\[760, 140\]"'
    }

    It 'SearchScreen.brs carries no colour literal: colours come from getTheme()' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $code.Length -gt 3000 | Should Be $true
        $code | Should Not Match '0x[0-9A-Fa-f]{6}'
        $code | Should Match 'm\.theme = getTheme\(\)'
    }
}

Describe 'Previous channel on Replay, guide read once, version (1.3.0)' {
    It 'prevIndex is reset in onPlayCommand and in exitPlayer' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        foreach ($sig in 'sub onPlayCommand\(\)', 'sub exitPlayer\(\)') {
            $body = Get-BrsBody $code $sig
            $body.Length -gt 100 | Should Be $true
            $body | Should Match 'm\.prevIndex = -1'
        }
    }

    It 'the Replay branch re-checks range, compatible and IsAdultGroup of the TARGET before playing' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $p = Get-BrsBody $code 'sub playPrevious\(\)'
        $p.Length -gt 200 | Should Be $true
        $p | Should Match 'm\.prevIndex >= 0 and m\.prevIndex < pl\.Count\(\)'
        $p | Should Match 'target\.compatible = true and not IsAdultGroup\(target\.group\)'
        $p | Should Match 'showToast\("No previous channel"\)'
        $iCheck = $p.IndexOf('IsAdultGroup(')
        $iPlay = $p.IndexOf('playIndex(m.prevIndex)')
        $iCheck | Should BeGreaterThan -1
        ($iCheck -lt $iPlay) | Should Be $true
        $key = Get-BrsBody $code 'function onKeyEvent\(key as string, press as boolean\) as boolean'
        $key | Should Match '(?s)key = "replay"\s+playPrevious\(\)'
    }

    It 'prevIndex is assigned from the outgoing channel in one place: guarded by idx <> currentIndex and by IsAdultGroup' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        # EVERY assignment to m.prevIndex that is not -1, in whatever form (comparisons after
        # "if " or "and " are not assignments)
        $assigns = @([regex]::Matches($code, '(?<!if )(?<!and )m\.prevIndex\s*=\s*([^\r\n]*)') | ForEach-Object { $_.Groups[1].Value.Trim() } | Where-Object { $_ -ne '-1' })
        $assigns.Count | Should Be 1
        $assigns[0] | Should Be 'm.currentIndex'
        ([regex]::Matches($code, 'm\.prevIndex = m\.currentIndex')).Count | Should Be 1
        $play = Get-BrsBody $code 'sub playIndex\(idx as integer\)'
        $iGuard = $play.IndexOf('if idx <> m.currentIndex')
        $iAdult = $play.IndexOf('if not IsAdultGroup(outgoing.group) then m.prevIndex = m.currentIndex')
        $iSet = $play.IndexOf('m.currentIndex = idx')
        $iGuard | Should BeGreaterThan -1
        ($iGuard -lt $iAdult) | Should Be $true
        ($iAdult -lt $iSet) | Should Be $true
        $play | Should Match 'if m\.prevIndex = idx then m\.prevIndex = -1'
    }

    It 'the 10 s Recent timer marks the channel as qualifying for Replay' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        (Get-BrsBody $code 'sub onRecentTimer\(\)') | Should Match 'm\.prevQualified = true'
        (Get-BrsBody $code 'sub playIndex\(idx as integer\)') | Should Match 'm\.prevQualified or m\.cameByReplay or viaReplay'
    }

    It 'the guide is read once in playIndex and not by the banner or the overlay' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $play = Get-BrsBody $code 'sub playIndex\(idx as integer\)'
        ([regex]::Matches($play, 'm\.global\.epg')).Count | Should Be 1
        $play | Should Match 'showMiniBanner\(channel, info\)'
        $play | Should Match 'updateOverlayData\(channel, info\)'
        foreach ($sig in 'sub showMiniBanner\(channel as object, info as object\)', 'sub updateOverlayData\(channel as object, info as object\)') {
            $body = Get-BrsBody $code $sig
            $body.Length -gt 100 | Should Be $true
            $body | Should Not Match 'm\.global\.epg'
        }
    }

    It 'Right in the player does NOT open the zapper: only Left does' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $key = Get-BrsBody $code 'function onKeyEvent\(key as string, press as boolean\) as boolean'
        $key.Length -gt 800 | Should Be $true
        ([regex]::Matches($key, 'openZapper\(\)')).Count | Should Be 1
        $key | Should Match '(?s)else if key = "left"\s+openZapper\(\)'
        $key | Should Not Match '"right"[^\r\n]*\r?\n\s*openZapper\(\)'
    }

    It 'the About version literal is 1.4.0 and the build date is 2026-12-04' {
        (Get-Content -Raw $settingsBrs) | Should Match '(?m)^\s*appVersion = "1\.4\.0"\s*$'
        (Get-Content -Raw $settingsBrs) | Should Match '(?m)^\s*buildDate = "2026-12-04"\s*$'
        (Get-Content -Raw (Join-Path $projectRoot 'manifest')) | Should Match '(?m)^major_version=1\s*$'
        (Get-Content -Raw (Join-Path $projectRoot 'manifest')) | Should Match '(?m)^minor_version=4\s*$'
        (Get-Content -Raw (Join-Path $projectRoot 'manifest')) | Should Match '(?m)^build_version=0\s*$'
    }
}

Describe 'Zap skips adult channels; Search and Replay hardening (1.3.0 round 2)' {
    It 'zapTargetOk skips an adult target only when the channel being left is not adult' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $h = Get-BrsBody $code 'function zapTargetOk\(ch as dynamic, fromAdult as boolean\) as boolean'
        $h.Length -gt 150 | Should Be $true
        $h | Should Match 'if ch\.compatible <> true then return false'
        $h | Should Match '(?s)if not fromAdult\s+if IsAdultGroup\(ch\.group\) then return false\s+end if'
        $h | Should Match 'return true\s+end function'
    }

    It 'zap decides fromAdult from the CURRENT channel and applies the helper to every candidate' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $z = Get-BrsBody $code 'sub zap\(stepDelta as integer\)'
        $z.Length -gt 300 | Should Be $true
        $z | Should Match 'fromAdult = IsAdultGroup\(cur\.group\)'
        $z | Should Match 'cur = m\.top\.playlist\[idx\]'
        $z | Should Match 'if zapTargetOk\(m\.top\.playlist\[idx\], fromAdult\)\s+playIndex\(idx\)'
        $z | Should Not Match 'ch\.compatible'
        $z | Should Match 'tries = count - 1'
        $iFrom = $z.IndexOf('fromAdult = IsAdultGroup')
        $iLoop = $z.IndexOf('for i = 1 to tries')
        $iFrom | Should BeGreaterThan -1
        ($iFrom -lt $iLoop) | Should Be $true
    }

    It 'both zap directions go through the same zap and the helper has no other caller' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        (Get-BrsBody $code 'sub zapUp\(\)') | Should Match 'zap\(-1\)'
        (Get-BrsBody $code 'sub zapDown\(\)') | Should Match 'zap\(1\)'
        ([regex]::Matches($code, 'zapTargetOk\(')).Count | Should Be 2      # the definition and the one call in zap
        ([regex]::Matches($code, 'sub zap\(')).Count | Should Be 1
        # the zapper panel is untouched: it picks by index and never calls the helper
        (Get-BrsBody $code 'sub onZapperSelected\(\)') | Should Not Match 'zapTargetOk|IsAdultGroup'
    }

    It 'playIndex reads and clears replayJump as its FIRST statements, before any return' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $play = Get-BrsBody $code 'sub playIndex\(idx as integer\)'
        $iRead = $play.IndexOf('viaReplay = m.replayJump')
        $iClear = $play.IndexOf('m.replayJump = false')
        $iReturn = $play.IndexOf('return')
        $iRead | Should BeGreaterThan -1
        ($iRead -lt $iClear) | Should Be $true
        ($iClear -lt $iReturn) | Should Be $true
        ([regex]::Matches($play, 'm\.replayJump')).Count | Should Be 2
    }

    It 'Right rebuilds the results only when a search is pending; hasItems still gates the move' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $go = Get-BrsBody $code 'sub goToResults\(\)'
        $go | Should Match '(?s)if m\.searchDirty\s+m\.searchTimer\.control = "stop"\s+performSearch\(\)\s+end if\s+if hasItems\(\) then focusGrid\(\)'
        (Get-BrsBody $code 'sub onQueryChanged\(\)') | Should Match 'm\.searchDirty = true'
        (Get-BrsBody $code 'sub performSearch\(\)') | Should Match 'm\.searchDirty = false'
    }

    It 'the function row words are scaled about the cell centre, letters keep the default size' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $init = Get-BrsBody $code 'sub init\(\)'
        $init | Should Match '(?s)if r = 6\s+lbl\.text = fnWords\[col\]\s+lbl\.width = 128\s+lbl\.translation = \[x - 16, y\]\s+lbl\.scale = \[0\.8, 0\.8\]\s+lbl\.scaleRotateCenter = \[64, 32\]\s+end if'
        ([regex]::Matches($code, 'lbl\.scale\s*=')).Count | Should Be 1
    }

    It 'Theme.brs no longer says CenterKeyboard is used by Search' {
        $t = Get-Content -Raw (Join-Path $projectRoot 'source\Theme.brs')
        $t.Length -gt 800 | Should Be $true
        $t | Should Match 'CenterKeyboard'
        $t | Should Not Match 'Used by Search'
    }
}

Describe 'Search key routing survives a press that moves focus away (1.3.1)' {
    It 'onKeyEvent returns false before any action when the screen is not visible' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $ev = Get-BrsBody $code 'function onKeyEvent\(key as string, press as boolean\) as boolean'
        $ev.Length -gt 300 | Should Be $true
        $iVis = $ev.IndexOf('if not m.top.visible then return false')
        $iRel = $ev.IndexOf('if key = "OK" and not press')
        $iKeys = $ev.IndexOf('onKeysKey(key)')
        $iGrid = $ev.IndexOf('onGridKey(key)')
        $iVis | Should BeGreaterThan -1
        ($iVis -lt $iRel) | Should Be $true
        ($iVis -lt $iKeys) | Should Be $true
        ($iVis -lt $iGrid) | Should Be $true
    }

    It 'the keyboard branch runs only while the explicit state says keyboard; the grid branch needs its own focus' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $ev = Get-BrsBody $code 'function onKeyEvent\(key as string, press as boolean\) as boolean'
        $ev | Should Match '(?s)if m\.keysFocused then return onKeysKey\(key\)\s+if m\.channelGrid\.hasFocus\(\) then return onGridKey\(key\)\s+return false'
        ([regex]::Matches($ev, 'onKeysKey\(key\)')).Count | Should Be 1
        $ev | Should Not Match 'hasFocus\(\)\s+then return onKeysKey|not m\.channelGrid\.hasFocus'
    }

    It 'm.keysFocused is assigned only in init, focusKeyboard and focusGrid' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        $total = [regex]::Matches($code, 'm\.keysFocused\s*=(?!=)')
        $total.Count | Should Be 3
        $inBodies = 0
        foreach ($sig in 'sub init\(\)', 'sub focusKeyboard\(\)', 'sub focusGrid\(\)') {
            $inBodies += [regex]::Matches((Get-BrsBody $code $sig), 'm\.keysFocused\s*=(?!=)').Count
        }
        $inBodies | Should Be 3
        (Get-BrsBody $code 'sub focusKeyboard\(\)') | Should Match 'm\.keysFocused = true'
        (Get-BrsBody $code 'sub focusGrid\(\)') | Should Match 'm\.keysFocused = false'
    }

    It 'an OK press while the state is grid never types: activateKey is reached only from onKeysKey' {
        $code = Get-BrsCode (Get-Content -Raw $searchBrs)
        ([regex]::Matches($code, 'activateKey\(\)')).Count | Should Be 2      # the definition and the one call
        (Get-BrsBody $code 'function onKeysKey\(key as string\) as boolean') | Should Match 'activateKey\(\)'
        (Get-BrsBody $code 'function onGridKey\(key as string\) as boolean') | Should Not Match 'activateKey|typeChar'
    }
}

Describe 'Automatic reconnect (1.4.0)' {
    It 'the limits are one literal with the specified numbers' {
        $raw = Get-Content -Raw $playerBrs
        ([regex]::Matches($raw, 'function playerLimits\(\)')).Count | Should Be 1
        $expect = [ordered]@{ STALL_NEW = '15.0'; STALL_REBUFFER = '10.0'; STALL_RESTART = '10.0'; BUDGET_PLAYED = '3'; BUDGET_NEW = '1'; STABLE_SEC = '60.0'; CAP_COUNT = '8'; CAP_WINDOW = '1800.0'; BACKOFF = '[1.0, 2.0, 3.0]'; NEVER = '1000000000.0' }
        $bad = @()
        foreach ($k in $expect.Keys) { if ((Get-PlayerLimit $k) -ne $expect[$k]) { $bad += ($k + '=' + (Get-PlayerLimit $k)) } }
        ($bad -join ';') | Should Be ''
    }

    It 'every watchdog arm reads a named limit, never a literal, and the file has no roTimespan' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        $calls = @([regex]::Matches($code, '(?<!sub )(?<![A-Za-z])armStallWatchdog\(([^)]*)\)') | ForEach-Object { $_.Groups[1].Value.Trim() } | Sort-Object)
        ($calls -join ',') | Should Be 'm.lim.STALL_NEW,m.lim.STALL_REBUFFER,m.lim.STALL_RESTART'
        $subs['playIndex'] | Should Match 'armStallWatchdog\(m\.lim\.STALL_NEW\)'
        $subs['onVideoStateChange'] | Should Match 'if m\.hasPlayed then armStallWatchdog\(m\.lim\.STALL_REBUFFER\)'
        $subs['restartCurrent'] | Should Match 'armStallWatchdog\(m\.lim\.STALL_RESTART\)'
        $code | Should Not Match 'roTimespan'
        $subs['init'] | Should Match 'm\.lim = playerLimits\(\)'
    }

    It 'onStallTimeout acts only when active and its deadline passed, stops the video, then raises a stall incident' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $b = $subs['onStallTimeout']
        $b | Should Match '(?s)^sub onStallTimeout\(\)\s+if not m\.active then return\s+if m\.stallDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.stallDeadline - 0\.25\s+rearmUntil\(m\.stallTimer, m\.stallDeadline\)\s+return\s+end if\s+m\.video\.control = "stop"\s+onIncident\("stall"\)\s+end sub'
        $b | Should Not Match 'failPlayback'
    }

    It 'onIncident returns early when inactive, already open or already pending, before it changes anything' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['onIncident'] | Should Match '(?s)^sub onIncident\(kind as string\)\s+if not m\.active then return\s+if m\.incidentOpen then return\s+if m\.reconnectPending then return\s+m\.incidentOpen = true'
    }

    It 'the error dialog is reachable only from the no-budget branch of onIncident' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        $b = $subs['onIncident']
        $iBudget = $b.IndexOf('if m.autoRetriesLeft > 0 and restartsInWindow() < m.lim.CAP_COUNT')
        $iGaveUp = $b.IndexOf('print "[PLAY] gave up"')
        $iFirst = $b.IndexOf('failPlayback(')
        $iBudget | Should BeGreaterThan 0
        ($iBudget -lt $iGaveUp) | Should Be $true
        ($iGaveUp -lt $iFirst) | Should Be $true
        ([regex]::Matches($b, 'failPlayback\(')).Count | Should Be 3
        ([regex]::Matches($code, '(?<!sub )failPlayback\(')).Count | Should Be 3
        ([regex]::Matches($code, '(?<!sub )showErrorDialog\(')).Count | Should Be 1
        $subs['onVideoStateChange'] | Should Not Match 'failPlayback|showErrorDialog'
    }

    It 'stopped and paused are never incidents; onIncident has exactly the three call sites' {
        $raw = Get-Content -Raw $playerBrs
        $code = Get-BrsCode $raw
        $state = (Get-BrsSubBodies $code)['onVideoStateChange']
        $state | Should Not Match 'state = "stopped"'
        $state | Should Not Match 'state = "paused"'
        $raw | Should Match 'NEVER incidents'
        $calls = @([regex]::Matches($code, '(?<!sub )onIncident\("(\w+)"\)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        ($calls -join ',') | Should Be 'error,finished,stall'
        $state | Should Match '(?s)else if state = "error"\s+onIncident\("error"\)'
        $state | Should Match '(?s)if not m\.hasPlayed then return\s.*?onIncident\("finished"\)'
    }

    It 'restartCurrent starts with the active guard and a positive control of what it must contain' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $b = $subs['restartCurrent']
        $lines = @($b -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        $lines[0] | Should Be 'sub restartCurrent()'
        $lines[1] | Should Be 'if not m.active then return'
        $b.Contains('node.url = channel.url') | Should Be $true
        foreach ($need in 'CreateObject("roSGNode", "ContentNode")', 'm.video.control = "play"', 'm.hasPlayed = false', 'armStallWatchdog(m.lim.STALL_RESTART)', 'm.incidentOpen = false', 'm.reconnectPending = false', 'm.reconnectStamps.Push(Uptime(0))') {
            $b.Contains($need) | Should Be $true
        }
    }

    It 'restartCurrent contains none of the tokens that would change the selection, Replay, Recent or the resume channel' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $b = $subs['restartCurrent']
        $b.Contains('m.video.control = "play"') | Should Be $true
        $b.Contains('m.reconnectStamps.Push(Uptime(0))') | Should Be $true
        $hits = @()
        foreach ($pat in 'm\.active\s*=(?!=)', 'm\.currentIndex\s*=(?!=)', 'prevIndex', 'prevQualified\s*=(?!=)', 'cameByReplay', 'replayJump', 'autoRetriesLeft', 'PushRecent', 'SaveLastChannel', 'ClearLastChannel', 'EpgFind', 'showMiniBanner', 'playIndex\(', 'zap', 'exitPlayer', 'showErrorDialog') {
            if ($b -match $pat) { $hits += $pat }
        }
        ($hits -join ' | ') | Should Be ''
    }

    It 'restartCurrent keeps Recent pending only for a channel that has not yet qualified' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['restartCurrent'] | Should Match '(?s)if m\.prevQualified\s+m\.recentPending = false\s+else\s+m\.recentPending = true\s+end if'
    }

    It 'onReconnectTimer returns before restartCurrent unless active, pending and past its deadline, and never touches the video itself' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $b = $subs['onReconnectTimer']
        $b | Should Match '(?s)^sub onReconnectTimer\(\)\s+if not m\.active or not m\.reconnectPending then return\s+if m\.reconnectDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.reconnectDeadline - 0\.25\s+rearmUntil\(m\.reconnectTimer, m\.reconnectDeadline\)\s+return\s+end if\s+restartCurrent\(\)\s+end sub'
        $b | Should Not Match 'video\.control'
    }

    It 'autoRetriesLeft is assigned in exactly init, playIndex, the first playing, onStableTimer and the onIncident decrement' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        $found = @()
        foreach ($k in ($subs.Keys | Sort-Object)) {
            $n = [regex]::Matches($subs[$k], 'm\.autoRetriesLeft\s*=(?!=)').Count
            if ($n -gt 0) { $found += ($k + '=' + $n) }
        }
        ($found -join ',') | Should Be 'init=1,onIncident=1,onStableTimer=1,onVideoStateChange=1,playIndex=1'
        ([regex]::Matches($code, 'm\.autoRetriesLeft\s*=(?!=)')).Count | Should Be 5
    }

    It 'each autoRetriesLeft write carries the specified value' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['playIndex'] | Should Match 'm\.autoRetriesLeft = m\.lim\.BUDGET_NEW'
        $subs['onVideoStateChange'] | Should Match '(?s)if not m\.playedSinceStart\s+m\.playedSinceStart = true\s+m\.autoRetriesLeft = m\.lim\.BUDGET_PLAYED\s+end if'
        $subs['onStableTimer'] | Should Match 'm\.autoRetriesLeft = m\.lim\.BUDGET_PLAYED'
        $subs['onIncident'] | Should Match 'm\.autoRetriesLeft = m\.autoRetriesLeft - 1'
        $subs['init'] | Should Match 'm\.autoRetriesLeft = 0'
    }

    It 'only what starts something cancels a pending reconnect: playIndex, exitPlayer and the dialog; never the zapper, overlay, long-OK or keys' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $callers = @($subs.Keys | Where-Object { $_ -ne 'cancelReconnect' -and $subs[$_] -match 'cancelReconnect\(\)' } | Sort-Object)
        ($callers -join ',') | Should Be 'exitPlayer,onPlayCommand,playIndex,showErrorDialog'
        $subs['cancelReconnect'] | Should Match '(?s)m\.reconnectTimer\.control = "stop"\s+m\.reconnectPending = false'
        $touch = @()
        foreach ($n in 'openZapper', 'closeZapper', 'onZapperSelected', 'onZapperFocused', 'showOverlay', 'hideOverlay', 'onOkLongPress', 'onKeyEvent', 'playPrevious') {
            $subs.ContainsKey($n) | Should Be $true
            if ($subs[$n] -match 'reconnect|incidentOpen') { $touch += $n }
        }
        ($touch -join ',') | Should Be ''
    }

    It 'onStableTimer refills the budget only while playing and after its deadline; the stable timer starts on playing and stops elsewhere' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['onStableTimer'] | Should Match '(?s)^sub onStableTimer\(\)\s+if not m\.active then return\s+if m\.video\.state <> "playing" then return\s+if m\.stableDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.stableDeadline - 0\.25\s+rearmUntil\(m\.stableTimer, m\.stableDeadline\)\s+return\s+end if\s+m\.autoRetriesLeft = m\.lim\.BUDGET_PLAYED\s+print "\[PLAY\] stable"'
        $state = $subs['onVideoStateChange']
        $state | Should Match 'if state <> "playing" then disarmStableTimer\(\)'
        $state | Should Match '(?s)else if state = "playing".*?armStableTimer\(\).*?else if state = "error"'
        foreach ($n in 'onIncident', 'playIndex', 'exitPlayer', 'showErrorDialog') { $subs[$n] | Should Match 'disarmStableTimer\(\)' }
        $subs['armStableTimer'] | Should Match 'm\.stableTimer\.duration = m\.lim\.STABLE_SEC'
    }

    It 'the hard cap of restarts in a window is checked before any restart is scheduled and fed by restartCurrent' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['onIncident'] | Should Match 'if m\.autoRetriesLeft > 0 and restartsInWindow\(\) < m\.lim\.CAP_COUNT'
        $subs['restartsInWindow'] | Should Match 'if now - st < m\.lim\.CAP_WINDOW then kept\.Push\(st\)'
        $subs['restartCurrent'] | Should Match 'm\.reconnectStamps\.Push\(Uptime\(0\)\)'
        $subs['playIndex'] | Should Match 'm\.reconnectStamps = \[\]'
    }

    It 'a queued stale timer fire is ignored: deadlines come from the global Uptime and a disarm sets them to never' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['armStallWatchdog'] | Should Match 'm\.stallDeadline = Uptime\(0\) \+ seconds'
        $subs['armReconnectTimer'] | Should Match 'm\.reconnectDeadline = Uptime\(0\) \+ seconds'
        $subs['armStableTimer'] | Should Match 'm\.stableDeadline = Uptime\(0\) \+ m\.lim\.STABLE_SEC'
        $subs['disarmStallWatchdog'] | Should Match 'm\.stallDeadline = m\.lim\.NEVER'
        $subs['disarmStableTimer'] | Should Match 'm\.stableDeadline = m\.lim\.NEVER'
        $subs['onStallTimeout'] | Should Match 'Uptime\(0\) < m\.stallDeadline - 0\.25'
        $subs['onReconnectTimer'] | Should Match 'Uptime\(0\) < m\.reconnectDeadline - 0\.25'
        $subs['onStableTimer'] | Should Match 'Uptime\(0\) < m\.stableDeadline - 0\.25'
    }

    It 'the reconnect caption replaces Loading while set, is shown by onIncident itself and cleared by playing and playIndex' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $state = $subs['onVideoStateChange']
        $iCap = $state.IndexOf('if m.reconnectCaption <> ""')
        $iLoad = $state.IndexOf('"Loading: "')
        $iCap | Should BeGreaterThan 0
        ($iCap -lt $iLoad) | Should Be $true
        $state | Should Match '(?s)else if state = "playing".*?m\.reconnectCaption = "".*?else if state = "error"'
        $subs['playIndex'] | Should Match 'm\.reconnectCaption = ""'
        $subs['onIncident'] | Should Match '(?s)m\.reconnectCaption = "Reconnecting\.\.\. \(" \+ attempt\.ToStr\(\) \+ "/" \+ total\.ToStr\(\) \+ "\)".*?m\.spinner\.visible = true.*?m\.loadingLabel\.text = m\.reconnectCaption\s+m\.loadingLabel\.visible = true'
    }

    It 'a buffering seen while a restart is pending or an incident is open arms no watchdog' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $state = $subs['onVideoStateChange']
        $iGuard = $state.IndexOf('if m.reconnectPending or m.incidentOpen then return')
        $iArm = $state.IndexOf('armStallWatchdog(m.lim.STALL_REBUFFER)')
        $iGuard | Should BeGreaterThan 0
        ($iGuard -lt $iArm) | Should Be $true
    }

    It 'the [PLAY] console lines are the specified five and never carry a channel name or URL' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $prints = @([regex]::Matches($code, '(?m)^\s*print "\[PLAY\][^\r\n]*') | ForEach-Object { $_.Value.Trim() })
        $prints.Count | Should Be 5
        $joined = $prints -join "`n"
        foreach ($need in '[PLAY] incident kind=', '[PLAY] gave up', '[PLAY] stable', '[PLAY] reconnect ok attempt=', '[PLAY] rebuffer ms=') { $joined.Contains($need) | Should Be $true }
        $bad = @($prints | Where-Object { $_ -match '\.name|recentName|channel|title|\.url|playlist|group' })
        ($bad -join ' | ') | Should Be ''
    }

    It 'playIndex starts every explicit play with a fresh budget, a clear incident state and the new-channel watchdog' {
        $play = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['playIndex']
        $iCancel = $play.IndexOf('cancelReconnect()')
        $iArm = $play.IndexOf('armStallWatchdog(m.lim.STALL_NEW)')
        $iCancel | Should BeGreaterThan 0
        ($iCancel -lt $iArm) | Should Be $true
        foreach ($need in 'm.incidentOpen = false', 'm.playedSinceStart = false', 'm.reconnectStamps = []', 'disarmStableTimer()') { $play.Contains($need) | Should Be $true }
    }

    It 'm.active becomes true only in playIndex and false only in init and exitPlayer' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        ([regex]::Matches($code, 'm\.active\s*=\s*true')).Count | Should Be 1
        $subs['playIndex'] | Should Match 'm\.active = true'
        $off = @($subs.Keys | Where-Object { $subs[$_] -match 'm\.active\s*=\s*false' } | Sort-Object)
        ($off -join ',') | Should Be 'exitPlayer,init'
    }

    It 'the two new timers exist in the XML and are found and observed in init' {
        $xml = Get-Content -Raw (Join-Path $projectRoot 'components\PlayerScreen.xml')
        $xml | Should Match '<Timer id="reconnectTimer" '
        $xml | Should Match '<Timer id="stableTimer" '
        $init = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['init']
        $init | Should Match 'm\.reconnectTimer = m\.top\.findNode\("reconnectTimer"\)'
        $init | Should Match 'm\.stableTimer = m\.top\.findNode\("stableTimer"\)'
        $init | Should Match 'm\.reconnectTimer\.observeField\("fire", "onReconnectTimer"\)'
        $init | Should Match 'm\.stableTimer\.observeField\("fire", "onStableTimer"\)'
    }

    It 'a rebuffer is timed only when a buffering follows playing, and the reconnect-ok line comes from the first playing after a restart' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $state = $subs['onVideoStateChange']
        $state | Should Match 'if m\.hasPlayed and prev = "playing" then m\.rebufferStart = Uptime\(0\)'
        $state | Should Match '(?s)if m\.awaitingOk\s+m\.awaitingOk = false\s+print "\[PLAY\] reconnect ok attempt="'
        $subs['restartCurrent'] | Should Match 'm\.awaitingOk = true'
    }

    It 'the key and state beacons are written from the player and the scene' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        $lines = @($subs['onKeyEvent'] -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        $lines[1] | Should Be 'if press then m.global.lastKeySec = m.global.nowSec'
        $subs['onVideoStateChange'] | Should Match 'if m\.active then m\.global\.playerState = state'
        $subs['exitPlayer'] | Should Match 'm\.global\.playerState = "off"'
        $scene = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $mainBrs)))['onKeyEvent']
        $sl = @($scene -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        $sl[1] | Should Be 'if press then m.global.lastKeySec = m.global.nowSec'
    }
}

Describe 'Health beat (1.4.0, source/main.brs)' {
    It 'the global fields are created on the global node BEFORE the scene exists' {
        $code = Get-BrsCode (Get-Content -Raw $entryBrs)
        $iNode = $code.IndexOf('gn = screen.getGlobalNode()')
        $iAdd = $code.IndexOf('gn.addFields({ lastKeySec: 0, playerState: "off" })')
        $iScene = $code.IndexOf('screen.CreateScene("MainScene")')
        $iNode | Should BeGreaterThan 0
        ($iNode -lt $iAdd) | Should Be $true
        ($iAdd -lt $iScene) | Should Be $true
    }

    It 'the loop wakes every 300 s and the beat runs on the timeout' {
        $code = Get-BrsCode (Get-Content -Raw $entryBrs)
        $code | Should Match 'msg = wait\(300000, m\.port\)'
        $code | Should Not Match 'wait\(0'
        $code | Should Match '(?s)if msg = invalid\s+nowSec = .*?print "\[HEALTH\] up="'
    }

    It 'only the registry section diag is opened or written, with one fixed key' {
        $code = Get-BrsCode (Get-Content -Raw $entryBrs)
        $sections = @([regex]::Matches($code, 'roRegistrySection", "(\w+)"\)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        ($sections -join ',') | Should Be 'diag'
        ([regex]::Matches($code, 'roRegistrySection')).Count | Should Be 2
        ([regex]::Matches($code, '\.Write\(')).Count | Should Be 1
        $code | Should Match 'sec\.Write\("lastSession", record\)'
        $code | Should Not Match 'userdata|settings|getRegistrySection|ChannelStore|Delete\('
    }

    It 'the record and the console lines are built from named variables only, never a channel, URL or token' {
        $raw = Get-Content -Raw $entryBrs
        $code = Get-BrsCode $raw
        $code | Should Not Match '(?i)playlist|channel|\burl\b|token|\.name|title|m\.top'
        $code | Should Match 'return "start=" \+ startSec\.ToStr\(\) \+ ";beat=" \+ beatSec\.ToStr\(\) \+ ";keyAge=" \+ keyAge\.ToStr\(\) \+ ";video=" \+ videoState \+ ";clean=" \+ clean\.ToStr\(\)'
        $prints = @([regex]::Matches($code, '(?m)^\s*print [^\r\n]*') | ForEach-Object { $_.Value.Trim() })
        $prints.Count | Should Be 2
        foreach ($p in $prints) { $p | Should Match '^print "\[HEALTH\] ' }
    }

    It 'clean=1 is written once, on isScreenClosed, and the launch and beat records say clean=0' {
        $code = Get-BrsCode (Get-Content -Raw $entryBrs)
        ([regex]::Matches($code, 'buildSessionRecord\([^\r\n]*, 1\)')).Count | Should Be 1
        ([regex]::Matches($code, 'buildSessionRecord\([^\r\n]*, 0\)')).Count | Should Be 2
        $code | Should Match '(?s)if msg\.isScreenClosed\(\)(?:(?!end if).)*?buildSessionRecord\([^\r\n]*, 1\)\)\s+return'
    }

    It 'the previous session is reported before the launch record overwrites it' {
        $code = Get-BrsCode (Get-Content -Raw $entryBrs)
        $iReport = $code.IndexOf('reportPreviousSession()')
        $iWrite = $code.IndexOf('writeSession(buildSessionRecord(startSec, startSec')
        $iReport | Should BeGreaterThan 0
        ($iReport -lt $iWrite) | Should Be $true
        $code | Should Match 'print "\[HEALTH\] previous session: lasted="'
    }
}

Describe 'Reconnect audit fixes (1.4.0)' {
    It 'the never sentinel is one named limit; no other numeric deadline literal exists' {
        $code = Get-BrsCode (Get-Content -Raw $playerBrs)
        $subs = Get-BrsSubBodies $code
        ([regex]::Matches($code, '1000000000')).Count | Should Be 1
        $code | Should Not Match '1\.0e9'
        foreach ($n in 'disarmStallWatchdog', 'disarmStableTimer', 'cancelReconnect') { $subs[$n] | Should Match 'Deadline = m\.lim\.NEVER' }
        $subs['init'] | Should Match 'm\.stallDeadline = m\.lim\.NEVER'
        $subs['init'] | Should Match 'm\.stableDeadline = m\.lim\.NEVER'
        $subs['init'] | Should Match 'm\.reconnectDeadline = m\.lim\.NEVER'
    }

    It 'each timer handler ignores a disarmed timer and re-arms THE SAME timer to its own deadline when a live fire looks early' {
        $subs = Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs))
        $subs['onStallTimeout'] | Should Match '(?s)if m\.stallDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.stallDeadline - 0\.25\s+rearmUntil\(m\.stallTimer, m\.stallDeadline\)\s+return\s+end if'
        $subs['onReconnectTimer'] | Should Match '(?s)if m\.reconnectDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.reconnectDeadline - 0\.25\s+rearmUntil\(m\.reconnectTimer, m\.reconnectDeadline\)\s+return\s+end if'
        $subs['onStableTimer'] | Should Match '(?s)if m\.stableDeadline >= m\.lim\.NEVER then return\s+if Uptime\(0\) < m\.stableDeadline - 0\.25\s+rearmUntil\(m\.stableTimer, m\.stableDeadline\)\s+return\s+end if'
    }

    It 'rearmUntil restarts the timer for the time left, never under 0.3 s, by stop-set-start, and leaves the deadline alone' {
        $b = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['rearmUntil']
        $b | Should Match '(?s)^sub rearmUntil\(timer as object, deadline as float\)\s+secs = deadline - Uptime\(0\)\s+if secs < 0\.3 then secs = 0\.3\s+timer\.control = "stop"\s+timer\.duration = secs\s+timer\.control = "start"\s+end sub'
        $b | Should Not Match 'deadline\s*=(?!=)'
    }

    It 'the reconnect branch of onIncident stops the Recent timer and holds Recent before the back-off is armed' {
        $b = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['onIncident']
        $iBudget = $b.IndexOf('if m.autoRetriesLeft > 0 and restartsInWindow()')
        $iStop = $b.IndexOf('m.recentTimer.control = "stop"')
        $iHold = $b.IndexOf('m.recentPending = not m.prevQualified')
        $iArm = $b.IndexOf('armReconnectTimer(m.lim.BACKOFF[slot])')
        $iGaveUp = $b.IndexOf('print "[PLAY] gave up"')
        $iBudget | Should BeGreaterThan 0
        ($iBudget -lt $iStop) | Should Be $true
        ($iStop -lt $iHold) | Should Be $true
        ($iHold -lt $iArm) | Should Be $true
        ($iArm -lt $iGaveUp) | Should Be $true
        $b | Should Not Match 'recentName'
    }

    It 'restartCurrent sets its state and arms the watchdog BEFORE the play command, which is its last statement' {
        $b = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['restartCurrent']
        $iPlay = $b.IndexOf('m.video.control = "play"')
        $iPlay | Should BeGreaterThan 0
        foreach ($need in 'm.hasPlayed = false', 'armStallWatchdog(m.lim.STALL_RESTART)', 'm.incidentOpen = false', 'm.reconnectPending = false', 'm.awaitingOk = true', 'm.video.content = node') {
            $i = $b.IndexOf($need)
            $i | Should BeGreaterThan 0
            ($i -lt $iPlay) | Should Be $true
            ($b.LastIndexOf($need) -lt $iPlay) | Should Be $true
        }
        $b | Should Match '(?s)m\.video\.control = "play"\s+end sub'
    }

    It 'onPlayCommand cancels a pending reconnect before the empty-playlist return' {
        $b = (Get-BrsSubBodies (Get-BrsCode (Get-Content -Raw $playerBrs)))['onPlayCommand']
        $iCancel = $b.IndexOf('cancelReconnect()')
        $iEmpty = $b.IndexOf('m.top.playlist.Count() = 0 then return')
        $iCancel | Should BeGreaterThan 0
        $iEmpty | Should BeGreaterThan 0
        ($iCancel -lt $iEmpty) | Should Be $true
    }
}

Describe 'Launch opens on Recent when Resume is off (1.4.0)' {
    It 'computeResume opens Recent only when the switch is off AND Recent is non-empty, after the spent guard' {
        $compute = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub computeResume\(\)')
        $compute.Length -gt 300 | Should Be $true
        $iSpent = $compute.IndexOf('if m.resumeSpent then return')
        $iOff = [regex]::Match($compute, 'if not IsResumeEnabled\(\)').Index
        $iSpent | Should BeGreaterThan 0
        $iOff | Should BeGreaterThan 0
        ($iSpent -lt $iOff) | Should Be $true
        $compute | Should Match '(?s)if not IsResumeEnabled\(\)\s+recents = LoadRecents\(\).*?if recents <> invalid and recents\.Count\(\) > 0\s+m\.openRecent = true.*?else.*?off: Recent is empty.*?return\s+end if'
        # the flag is raised in exactly one place, and only inside the off branch
        ([regex]::Matches((Get-BrsCode (Get-Content -Raw $channelsBrs)), 'm\.openRecent = true')).Count | Should Be 1
    }

    It 'onPlaylistChange jumps the rail to index 2 for openRecent, between the resume jump and Favorites' {
        $change = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub onPlaylistChange\(\)')
        $change | Should Match '(?s)jumpToItem = m\.resume\.cat\s+else if m\.openRecent and m\.categoryList\.content\.getChildCount\(\) > 2\s+m\.categoryList\.jumpToItem = 2\s+else\s+m\.categoryList\.jumpToItem = 1'
        $change | Should Match '(?s)m\.openRecent = false.*?computeResume\(\)'
    }

    It 'the launch-recent branch never starts playback and adds no write' {
        $compute = Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub computeResume\(\)')
        $off = [regex]::Match($compute, '(?s)if not IsResumeEnabled\(\).*?\r?\n    end if').Value
        $off.Length -gt 150 | Should Be $true
        $off | Should Not Match 'playRequest'
        $off | Should Not Match 'Save|Clear|Write|Flush|Delete'
        ([regex]::Matches((Get-BrsCode (Get-BrsBody (Get-Content -Raw $channelsBrs) 'sub onResumeCommand\(\)')), 'playRequest')).Count | Should Be 1
    }

    It 'the [RESUME] off and none lines are literals and carry no channel name' {
        $raw = Get-Content -Raw $channelsBrs
        $code = Get-BrsCode $raw
        foreach ($note in 'off: opening Recent', 'off: Recent is empty', 'none: nothing stored', 'none: not found or not allowed') {
            ([regex]::Matches($code, 'm\.resumeNote = "' + [regex]::Escape($note) + '"')).Count -ge 1 | Should Be $true
        }
        $cmd = Get-BrsCode (Get-BrsBody $raw 'sub onResumeCommand\(\)')
        $cmd | Should Match 'print "\[RESUME\] " [+] m\.resumeNote'
        $cmd | Should Match 'print "\[RESUME\] none: not found or not allowed"'
        # no RESUME print in the resume path concatenates anything but the note, the cat and the index
        $resumeLines = @($cmd -split '\r?\n' | Where-Object { $_ -match 'print "\[RESUME\]' })
        $resumeLines.Count -ge 3 | Should Be $true
        foreach ($line in $resumeLines) {
            $rest = $line -replace '"[^"]*"', ''
            foreach ($ok in 'print', 'if', 'then', 'else', 'm.resumeNote', 'r.cat.ToStr()', 'idx.ToStr()', '<>', '+') { $rest = $rest.Replace($ok, '') }
            $rest.Trim() | Should Be ''
        }
    }
}
