<#
.SYNOPSIS
    Makes made-up test data for My Top 10s: a music folder of short test tones and a data folder with sample lists.

.DESCRIPTION
    Not part of the release. Every song, artist and list here is made up (no real music, no personal data).
    -Root gets:
        Music\   test tones made with FFmpeg: MP3s with ID3 tags in Artist\Album\ folders, a FLAC with Vorbis
                 comments, and a WAV named "Artist - Title.wav" (no tags), so all three ways of reading a
                 title and artist are used
        Data\    settings.json (MusicFolder = Root\Music) and lists.json with three sample lists: TV Themes
                 (ten songs, some with no file linked, one whose file has gone), 80s and Chill-Out
        Import\  a .txt, .csv, .m3u8 and Word .docx to import
    Then run the app with   $env:MT_DATA_DIR = '<Root>\Data'   (see tools\Test-Start.ps1).

.EXAMPLE
    .\tools\New-TestData.ps1 -Root "$env:TEMP\MyTop10sTest"

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>
#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root, [switch]$NoMusic)

$ErrorActionPreference = 'Stop'
$ffmpeg = (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $ffmpeg -and -not $NoMusic) { throw 'FFmpeg is needed to make the test tones (winget install Gyan.FFmpeg), or use -NoMusic.' }

$music = Join-Path $Root 'Music'; $data = Join-Path $Root 'Data'; $imp = Join-Path $Root 'Import'
foreach ($d in $music, $data, $imp) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

# Made-up songs: Title, Artist, Album, kind of file.
$songs = @(
    @('Harbour Lights', 'The Seaside Strings', 'Coastal Themes', 'mp3'),
    @('Midnight Detective', 'Sax & Shadows', 'Late Night TV', 'mp3'),
    @('Village Green Theme', 'Little Ashby Brass Band', 'Brass on the Box', 'mp3'),
    @('Space Patrol 3000', 'The Orbiters', 'Galaxy Hits', 'mp3'),
    @('Kitchen Quest', "Chef's Ensemble", 'Teatime Telly', 'flac'),
    @('Sunday Teatime', 'Penny Whistle Trio', 'Teatime Telly', 'mp3'),
    @('Weather Watch', 'Isobar Orchestra', 'Forecasts', 'wav'),
    @('Quiz Night Fanfare', 'The Buzzers', 'Game Show Gold', 'mp3'),
    @('Neon Highway', 'Synth Runners', 'Night Drive', 'mp3'),
    @('Cassette Summer', 'The Walkmen Club', 'Night Drive', 'mp3'),
    @('Slow Tide', 'Driftwood', 'Sea Air', 'mp3'),
    @('Lanterns', 'Driftwood', 'Sea Air', 'mp3')
)
if (-not $NoMusic) {
    $i = 0
    foreach ($s in $songs) {
        $i++
        $freq = 220 + 40 * $i
        switch ($s[3]) {
            'wav' { $out = Join-Path $music ('{0} - {1}.wav' -f $s[1], $s[0]); $meta = @() }
            default {
                $dir = Join-Path (Join-Path $music $s[1]) $s[2]
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $out = Join-Path $dir ('{0:00} {1}.{2}' -f $i, $s[0], $s[3])
                $meta = @('-metadata', "title=$($s[0])", '-metadata', "artist=$($s[1])", '-metadata', "album=$($s[2])")
            }
        }
        if (Test-Path -LiteralPath $out) { continue }
        $codec = switch ($s[3]) { 'mp3' { @('-c:a', 'libmp3lame', '-b:a', '128k', '-id3v2_version', '3') } 'flac' { @('-c:a', 'flac') } default { @('-c:a', 'pcm_s16le') } }
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=$($freq):duration=25" -af 'volume=0.25' @meta @codec $out
    }
}

# Sample lists (made up). Some songs have no file yet (Find my songs links them), one file has gone.
$mp = { param([string]$Artist, [string]$Album, [int]$N, [string]$Title) Join-Path $music ('{0}\{1}\{2:00} {3}.mp3' -f $Artist, $Album, $N, $Title) }
$lists = [ordered]@{
    Version = 1; Categories = @('80s', 'Chill-Out', 'TV Themes')
    Lists = @(
        [ordered]@{ Id = 'sample-tv'; Name = 'My top 10 TV themes'; Category = 'TV Themes'; Created = '2026-12-19'; Songs = @(
                [ordered]@{ Title = 'Harbour Lights'; Artist = 'The Seaside Strings'; Path = (& $mp 'The Seaside Strings' 'Coastal Themes' 1 'Harbour Lights'); Note = 'Always makes me think of summer holidays' },
                [ordered]@{ Title = 'Midnight Detective'; Artist = 'Sax & Shadows'; Path = (& $mp 'Sax & Shadows' 'Late Night TV' 2 'Midnight Detective'); Note = '' },
                [ordered]@{ Title = 'Space Patrol 3000'; Artist = 'The Orbiters'; Path = ''; Note = 'Saturday mornings' },
                [ordered]@{ Title = 'Village Green Theme'; Artist = 'Little Ashby Brass Band'; Path = (& $mp 'Little Ashby Brass Band' 'Brass on the Box' 3 'Village Green Theme'); Note = '' },
                [ordered]@{ Title = 'Kitchen Quest'; Artist = "Chef's Ensemble"; Path = ''; Note = '' },
                [ordered]@{ Title = 'Sunday Teatime'; Artist = 'Penny Whistle Trio'; Path = (Join-Path $music 'Old Folder\Sunday Teatime.mp3'); Note = '' },
                [ordered]@{ Title = 'Weather Watch'; Artist = 'Isobar Orchestra'; Path = ''; Note = 'Yes, really' },
                [ordered]@{ Title = 'Quiz Night Fanfare'; Artist = 'The Buzzers'; Path = (& $mp 'The Buzzers' 'Game Show Gold' 8 'Quiz Night Fanfare'); Note = '' },
                [ordered]@{ Title = 'Hilltop Vet'; Artist = 'Country Fiddles'; Path = ''; Note = '' },
                [ordered]@{ Title = 'News at Nine'; Artist = 'Newsroom Pulse'; Path = ''; Note = '' }
            )
        },
        [ordered]@{ Id = 'sample-80s'; Name = 'Best of the 80s'; Category = '80s'; Created = '2026-12-19'; Songs = @(
                [ordered]@{ Title = 'Neon Highway'; Artist = 'Synth Runners'; Path = ''; Note = '' },
                [ordered]@{ Title = 'Cassette Summer'; Artist = 'The Walkmen Club'; Path = ''; Note = '' }
            )
        },
        [ordered]@{ Id = 'sample-chill'; Name = 'Sunday chill-out'; Category = 'Chill-Out'; Created = '2026-12-19'; Songs = @(
                [ordered]@{ Title = 'Slow Tide'; Artist = 'Driftwood'; Path = ''; Note = '' },
                [ordered]@{ Title = 'Lanterns'; Artist = 'Driftwood'; Path = ''; Note = '' }
            )
        }
    )
}
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText((Join-Path $data 'lists.json'), (ConvertTo-Json -InputObject $lists -Depth 8), $utf8)
[IO.File]::WriteAllText((Join-Path $data 'settings.json'), (ConvertTo-Json -InputObject ([ordered]@{ Look = 'System'; MusicFolder = $music; AutoLink = $true; LastList = 'sample-tv' })), $utf8)
Remove-Item -LiteralPath (Join-Path $data 'Local') -Recurse -Force -ErrorAction SilentlyContinue

# Files to import.
[IO.File]::WriteAllText((Join-Path $imp 'Old lists.txt'), @"
My top 10 game shows
1. The Buzzers - Quiz Night Fanfare
2. Spin Brothers - Wheel of Luck
3. The Contestants - Final Round

Rainy day songs
Driftwood - Slow Tide
Driftwood - Lanterns
"@, $utf8)
[IO.File]::WriteAllText((Join-Path $imp 'Lists.csv'), @"
List,Category,No,Title,Artist,Note
Road trip,Driving,2,Cassette Summer,The Walkmen Club,
Road trip,Driving,1,Neon Highway,Synth Runners,Windows down
"@, $utf8)
[IO.File]::WriteAllText((Join-Path $imp 'Sea songs.m3u8'), "#EXTM3U`r`n#EXTINF:25,Driftwood - Slow Tide`r`n..\Music\Driftwood\Sea Air\11 Slow Tide.mp3`r`n#EXTINF:25,The Seaside Strings - Harbour Lights`r`n..\Music\The Seaside Strings\Coastal Themes\01 Harbour Lights.mp3`r`n", $utf8)
# A small Word document, made by hand (one paragraph per line).
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$docx = Join-Path $imp 'Christmas.docx'
Remove-Item -LiteralPath $docx -ErrorAction SilentlyContinue
$paras = @('Top Christmas telly themes', '1) Snowy Village - The Carol Bells', '2) Reindeer Express - Jingle Section', '3) Fireside Tales - The Story Strings')
$body = ($paras | ForEach-Object { '<w:p><w:r><w:t xml:space="preserve">' + [Security.SecurityElement]::Escape($_) + '</w:t></w:r></w:p>' }) -join ''
$zip = [IO.Compression.ZipFile]::Open($docx, 'Create')
try {
    $add = { param($Name, $Text) $e = $zip.CreateEntry($Name); $w = New-Object IO.StreamWriter ($e.Open()), $utf8; $w.Write($Text); $w.Dispose() }
    & $add '[Content_Types].xml' '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>'
    & $add '_rels/.rels' '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'
    & $add 'word/document.xml' ('<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' + $body + '</w:body></w:document>')
} finally { $zip.Dispose() }

Write-Output "Test data in $Root (music: $(@(Get-ChildItem -LiteralPath $music -Recurse -File).Count) files)"
