<#
    Start test (not in the release). Make made-up test data first, then run the app with this test:
        .\tools\New-TestData.ps1 -Root "$env:TEMP\MyTop10sTest"
        $env:MT_DATA_DIR = "$env:TEMP\MyTop10sTest\Data"; $env:MT_SELFTEST = (Resolve-Path .\tools\Test-Start.ps1)
        powershell -NoProfile -STA -File .\src\My-Top-10s.ps1
    Dot-sourced by the app just before its window shows. Checks the helpers and the import readers, waits for
    the music index, checks missing songs were linked, searches it, moves songs, plays a countdown for a
    moment, makes a playlist and a picture, opens every window and saves pictures of them to the data folder,
    logs what happened (TEST lines in the log), then closes. Set MT_TEST_KEEP=1 to leave the window open.
#>
$script:TestStep = 0
$script:TestT0 = Get-Date
$script:TestFails = 0
$script:TestRoot = Split-Path -Parent $script:DataDir
function Save-TestShot([string]$Name, $Visual = $script:Window.Content) {
    $m = $Visual.Margin
    $w = [int]($Visual.ActualWidth + $m.Left + $m.Right); $h = [int]($Visual.ActualHeight + $m.Top + $m.Bottom)
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    <# Opens a dialog, saves a picture of it a moment later and closes it. #>
    $script:TestShotName = $Name
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(1200)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                Save-TestShot $script:TestShotName $w.Content
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
}

$script:Window.Add_ContentRendered({
        # Helpers and the import readers (no window needed).
        Test-Check 'Norm' ([MyTop10s.Library]::Norm('The Beatles & Co.') -eq 'beatles and co') ([MyTop10s.Library]::Norm('The Beatles & Co.'))
        Test-Check 'Core drops extras' ([MyTop10s.Library]::Core('Song (Remastered 2011) feat. Someone') -eq 'song') ([MyTop10s.Library]::Core('Song (Remastered 2011) feat. Someone'))
        $g = [MyTop10s.Library]::Guess('C:\M\10cc - Rubber Duck.mp3')
        Test-Check 'Guess keeps a number that is part of the name' ($g[0] -eq 'Rubber Duck' -and $g[1] -eq '10cc') ($g -join ' | ')
        $g = [MyTop10s.Library]::Guess('C:\M\Artist X\Album\03 - Some Song.mp3')
        Test-Check 'Guess from Artist\Album\03 - Title' ($g[0] -eq 'Some Song' -and $g[1] -eq 'Artist X') ($g -join ' | ')
        $s = ConvertFrom-SongLine '3. The Buzzers - Quiz Night Fanfare' $false $true
        Test-Check 'Song line with number' ($s.Title -eq 'Quiz Night Fanfare' -and $s.Artist -eq 'The Buzzers') "$($s.Title) | $($s.Artist)"
        $s = ConvertFrom-SongLine 'Slow Tide by Driftwood' $false $false
        Test-Check 'Song line with by' ($s.Title -eq 'Slow Tide' -and $s.Artist -eq 'Driftwood') "$($s.Title) | $($s.Artist)"
        $imp = Join-Path $script:TestRoot 'Import'
        $b = @(Read-ImportFile (Join-Path $imp 'Old lists.txt') $false)
        Test-Check 'Import .txt: two lists' ($b.Count -eq 2 -and $b[0].Name -eq 'My top 10 game shows' -and $b[0].Items.Count -eq 3 -and $b[1].Items.Count -eq 2) (($b | ForEach-Object { "$($_.Name)=$($_.Items.Count)" }) -join ', ')
        $b = @(Read-ImportFile (Join-Path $imp 'Lists.csv') $false)
        Test-Check 'Import .csv: list, category and order' ($b.Count -eq 1 -and $b[0].Category -eq 'Driving' -and $b[0].Items[0].Title -eq 'Neon Highway') "$($b[0].Name) / $($b[0].Category) / $($b[0].Items[0].Title)"
        $b = @(Read-ImportFile (Join-Path $imp 'Sea songs.m3u8') $false)
        Test-Check 'Import .m3u8 with files' ($b[0].Items.Count -eq 2 -and (Test-Path -LiteralPath $b[0].Items[0].Path)) "$($b[0].Items[0].Title) -> $($b[0].Items[0].Path)"
        $b = @(Read-ImportFile (Join-Path $imp 'Christmas.docx') $false)
        Test-Check 'Import .docx' ($b.Count -eq 1 -and $b[0].Name -eq 'Top Christmas telly themes' -and $b[0].Items.Count -eq 3 -and $b[0].Items[0].Artist -eq 'Snowy Village') "$($b[0].Name): $(($b[0].Items | ForEach-Object { $_.Title + '/' + $_.Artist }) -join ', ')"
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(500)
        $t.Add_Tick({
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        2 {
                            Test-Check 'Three sample lists' ($script:Lists.Count -eq 3) "$($script:Lists.Count)"
                            Test-Check 'Opened the last list' ($script:Current -and $script:Current.Id -eq 'sample-tv') "$($script:Current.Name)"
                            Test-Check 'Grouped by category' ($script:ListView.Groups.Count -eq 3) "$($script:ListView.Groups.Count) groups"
                            Test-Check 'Status bar counts' ($ui.TxtCounts.Text -like '3 lists in 3 categories*') $ui.TxtCounts.Text
                        }
                        { $_ -ge 3 -and $_ -lt 60 } {
                            if ($script:IndexJob -and -not $script:IndexJob.Done) { return }
                            if ($script:TestStep -lt 6) { return }
                            Test-Check 'Music index read' ($script:Tracks.Count -eq 12) "$($script:Tracks.Count) songs"
                            $tags = @($script:Tracks | Where-Object { $_.Title -eq 'Kitchen Quest' })[0]
                            Test-Check 'FLAC tags read' ($tags.Artist -eq "Chef's Ensemble") "$($tags.Title) / $($tags.Artist)"
                            $wav = @($script:Tracks | Where-Object { $_.Path -like '*.wav' })[0]
                            Test-Check 'WAV title from its file name' ($wav.Title -eq 'Weather Watch' -and $wav.Artist -eq 'Isobar Orchestra') "$($wav.Title) / $($wav.Artist)"
                            $l = $script:Current
                            $sunday = $l.Songs | Where-Object { $_.Title -eq 'Sunday Teatime' }
                            Test-Check 'Missing file linked by itself' ($sunday.State -eq 'ok') $sunday.Path
                            Test-Check 'No-file songs linked' (($l.Songs | Where-Object { $_.Title -eq 'Space Patrol 3000' }).State -eq 'ok')
                            Test-Check 'Unknown songs stay not found' ($l.Missing -eq 2) "$($l.Missing) not found"
                            $hits = [MyTop10s.Library]::Search($script:Tracks, 'driftwood tide', 10)
                            Test-Check 'Search' ($hits.Count -eq 1 -and $hits[0].Title -eq 'Slow Tide') "$($hits.Count)"
                            $ui.TxtSearch.Text = 'orbiters'
                            $script:TestStep = 60
                        }
                        61 {
                            Test-Check 'List search finds songs' (@($script:ListView).Count -eq 1) "$(@($script:ListView).Count) shown"
                            $ui.TxtSearch.Clear()
                            $first = $script:Current.Songs[0]
                            Move-Song 0 2
                            Test-Check 'Move a song' ($script:Current.Songs[2] -eq $first -and $first.Number -eq 3) "now number $($first.Number)"
                            Move-Song 2 0
                            Start-Queue 'Countdown'
                        }
                        66 {
                            $s = $script:Queue[$script:QueuePos]
                            Test-Check 'Countdown starts at the bottom' ($script:QueueMode -eq 'Countdown' -and $s.Number -eq 8) "number $($s.Number) ($($s.Title))"
                            $ui.SldVolume.Value = 35
                            Test-Check 'Volume slider' ([Math]::Abs($script:Player.Volume - 0.35) -lt 0.01 -and $ui.TxtVolume.Text -eq '35%' -and $script:Settings.Volume -eq 35) "player $($script:Player.Volume), $($ui.TxtVolume.Text)"
                            $ui.BtnMute.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'Speaker button turns the sound off' ($script:Player.Volume -eq 0) "$($script:Player.Volume)"
                            $ui.BtnMute.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'and back on' ([Math]::Abs($script:Player.Volume - 0.35) -lt 0.01) "$($script:Player.Volume)"
                            $ui.SldVolume.Value = 80
                            Test-Check 'Playing' ($script:Player.Position.TotalSeconds -gt 0.3) "$($script:Player.Position.TotalSeconds) s, $($ui.TxtNowInfo.Text)"
                            Save-TestShot 'test-playing.png'
                            Start-QueueItem ($script:QueuePos + 1)
                            $ui.BtnNext.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            $ui.BtnPrev.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'Countdown: Next then Previous' ($script:Queue[$script:QueuePos].Number -eq 7 -and $ui.BtnPrev.IsEnabled -and $ui.BtnNext.IsEnabled) "$($script:Queue[$script:QueuePos].Number)"
                            Test-Check 'Next goes up the list' ($script:Queue[$script:QueuePos].Number -lt $s.Number) "$($script:Queue[$script:QueuePos].Number)"
                            Stop-Player
                            $ui.LstSongs.SelectedIndex = -1
                            $ui.BtnNext.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'Next with nothing playing starts number 1' ($script:Queue -and $script:Queue[$script:QueuePos].Number -eq 1) "$($ui.TxtNowInfo.Text)"
                            Start-Queue 'One' $script:Current.Songs[2]
                            $ui.BtnNext.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'Next after one song plays the one below' ($script:Queue[$script:QueuePos].Number -eq 4) "$($script:Queue[$script:QueuePos].Number)"
                            $ui.BtnPrev.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            $ui.BtnPrev.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
                            Test-Check 'Previous plays the one above' ($script:Queue[$script:QueuePos].Number -eq 2) "$($script:Queue[$script:QueuePos].Number)"
                            Stop-Player
                            Test-Check 'Previous and Next ready with nothing playing' ($ui.BtnPrev.IsEnabled -and $ui.BtnNext.IsEnabled)
                            $pl = Join-Path $script:DataDir 'test playlist.m3u8'
                            Export-Playlist 'Countdown' $pl
                            $lines = @(Get-Content -LiteralPath $pl -Encoding UTF8)
                            Test-Check 'Playlist made' ($lines[0] -eq '#EXTM3U' -and @($lines | Where-Object { $_ -notlike '#*' }).Count -eq 8) "$($lines.Count) lines"
                            $pic = Save-ListPicture -Target (Join-Path $script:DataDir 'test-picture.png')
                            Test-Check 'Picture saved' ([bool]$pic -and (Get-Item -LiteralPath $pic).Length -gt 20000) "$((Get-Item -LiteralPath $pic).Length) bytes"
                            $doc = New-ListDocument $script:Current
                            Test-Check 'Print page made' ($doc.Blocks.Count -ge 3)
                            Test-Check 'lists.json saved' (Test-Path -LiteralPath $script:ListsPath)
                            $ui.LstSongs.SelectedIndex = -1; $ui.LstSongs.ScrollIntoView($script:Current.Songs[0])
                            Set-Status 'Pick a list on the left.'
                        }
                        67 { Save-TestShot 'test-main.png' }
                        68 {
                            $this.Stop()
                            Show-TestDialog { Show-Settings } 'test-settings.png'
                            Show-TestDialog { Show-About -Owner $script:Window } 'test-about.png'
                            Show-TestDialog { Show-Help } 'test-help.png'
                            Show-TestDialog { [void](Show-ListForm -Title 'New list' -Name 'Test' -Category 'TV Themes') } 'test-listform.png'
                            Show-TestDialog { [void](Show-SongForm -Song $script:Current.Songs[0] -Title 'Number 1') } 'test-songform.png'
                            Show-TestDialog { [void](Show-FindForm -Query 'harbour') } 'test-find.png'
                            Show-TestDialog { Show-CategoriesForm } 'test-categories.png'
                            Show-TestDialog { [void](Show-ImportForm -Path (Join-Path (Join-Path $script:TestRoot 'Import') 'Old lists.txt')) } 'test-import.png'
                            $this.Start()
                        }
                        69 {
                            Write-AppLog ("TEST done in {0:0}s, {1} failed" -f ((Get-Date) - $script:TestT0).TotalSeconds, $script:TestFails)
                            $this.Stop()
                            if (-not $env:MT_TEST_KEEP) { $script:Window.Close() }
                        }
                    }
                } catch { $script:TestFails++; Write-AppLog "TEST step $($script:TestStep) failed: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
            })
        $t.Start()
    })
