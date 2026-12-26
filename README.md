<p align="center"><img src="docs/img/icon.png" width="160" alt="Crow's icon: a square blue crow with a green beetle in its beak"></p>

<h1 align="center">Crow</h1>

<p align="center">A free, open-source antivirus app for macOS, watched over by a crow that eats bugs.</p>

<p align="center"><a href="https://github.com/HEAPTRASH/crow/releases/latest/download/Crow.dmg"><b>Download for Mac</b></a> · <a href="https://heaptrash.github.io/crow/">Website</a> · macOS 15 or later</p>

![Crow's window saying "Caught 2 bugs", with two made-up files in a list](docs/img/app-caught.webp)

## What it does

- **Scans your files** with the malware rules Apple ships inside macOS, plus Elastic's public Mac rules. It looks inside zips, tarballs, installers and disk images.
- **Checks new files** in Downloads, Desktop and Mail soon after they arrive.
- **Pauses running malware** until you decide what to do.
- **Pauses suspicious behaviour**, like a script piped straight from the internet, a fake password window or commands that were scrambled to hide them.
- **Locks up what it catches**, so it can't open or run, and deletes it after 30 days. Protected files need an administrator's password.
- **Lists what starts with your Mac** and who signed it, and tells you when something new appears.
- **Shows who's paying attention**: apps that read every key you type or use the microphone, and whether the camera is on.
- **Tidies up**: clears caches and logs, uninstalls apps along with what they leave behind, and finds big files. Only things apps rebuild are deleted, plus what's already in the Trash if you tick it. Everything else goes to the Trash.

Your files are only ever checked on your Mac. The one thing Crow does online is look for a newer bug list on GitHub. It never uploads anything. If you report a file, Crow only fills in a form in your browser, and nothing is public until you send it.

## Install

1. Open [Crow.dmg](https://github.com/HEAPTRASH/crow/releases/latest/download/Crow.dmg) and drag Crow into Applications.
2. Open Crow once. macOS will say it can't check it for malware, because Crow isn't notarized by Apple yet. Close the message, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
3. Switch Crow on under **Privacy & Security > Full Disk Access**. Until you do, it can't check your files, so it sleeps.

After you replace Crow with a newer version, macOS may ask you to do steps 2 and 3 again. If Crow is already on the list, remove it and add it back.

## Limits

This is an early version. Keep your backups.

- It only knows malware on its lists. A clean scan doesn't prove a file is safe.
- It can't block a program before it opens. That needs Apple's Endpoint Security entitlement, which takes a paid developer account and Apple's approval.
- It looks at running programs every two seconds, so it can miss a command that's over sooner.
- It can't pause programs that run as administrator, only lock them up.
- It can't look inside password-protected archives or encrypted disk images, and says so when it finds one. Installers that use Apple's newer pbzx compression are only checked from the outside.
- macOS doesn't say which app is using the camera, so neither does Crow.

## Report a file

This comes with Crow 0.2.

- **Crow missed something:** click **Check one file…**, pick it, then click **Report it**.
- **Crow is wrong about a file:** click **Keep** or **Restore**, then choose to report a false alarm.

Both open a GitHub form with the file's fingerprint, not the file, its name or where it is. You need a GitHub account, and anyone can read what you send. Once somebody has checked your report, every Crow gets the answer with its next bug list.

## Build

Open `Crow.xcodeproj` in Xcode 27, pick your own team under Signing, and run.

- `swift test` runs the tests for everything behind the windows.
- `Scripts/make-dmg.sh` builds Crow for Apple silicon and Intel and packs it into `build/Crow.dmg`.

## The bug list

Apple's rules update with macOS. The rest is `Crow/Rules/bugs.crow`: Elastic's rules plus `BugList/behaviour.yar`, compressed and signed. Every four hours Crow looks for a newer one in the [`bug-list` release](https://github.com/HEAPTRASH/crow/releases/tag/bug-list). It only accepts lists signed with Crow's key, and refuses one that blames macOS's own programs.

- Every six hours a [job](.github/workflows/bug-list.yml) looks for new Elastic rules and confirmed reports, tries the new list out on a clean Mac, signs it and publishes it.
- To confirm a report, look its fingerprint up on [VirusTotal](https://www.virustotal.com) first, then give the report the `confirmed` label. The job adds it to `BugList/reported.txt` and closes the report. It refuses reports that were edited after they were sent. To take a file off the list, delete its line.
  - If it says "main program of an app", check that the fingerprint isn't a launcher that good apps use too, like the ones from Platypus or Java.
  - If the job fails with "The bug list blames", somebody reported a normal program. Remove `confirmed` from the report with that fingerprint.
  - GitHub pauses the job after 60 days without any change to the project, and sends an email first. **Enable workflow** on the Actions page starts it again.
- `Scripts/update-rules.sh` does the same on your own Mac, without publishing.
- `swift run crow-feed key` makes a signing key in `~/.crow/signing-key` and prints the public half, which goes in `Sources/CrowCore/Feed.swift`. You only need this for your own version of Crow. Keep the key private and backed up: without it, installed copies can't get new lists.

## The crow

The mascot is modelled and painted by `design/mascot/crow.py`, animated by `animate.py` and packed into video by `encode.swift`. Each file says how to run it.

## Credits

- [KnockKnock, ReiKey and DumpBTM](https://github.com/objective-see) by Objective-See (GPL-3.0): what starts by itself, and who reads the keyboard
- [Mole](https://github.com/tw93/Mole) by tw93 (GPL-3.0): which files a cleaner must leave alone
- [YARA](https://github.com/VirusTotal/yara) 4.6.0 by VirusTotal (BSD-3-Clause): scanning engine, in `Vendor/CYara`
- [Elastic protections-artifacts](https://github.com/elastic/protections-artifacts): malware rules, in `Crow/Rules`, under the [Elastic License 2.0](Crow/Rules/elastic-LICENSE.txt), not the GPL
- [XProtect-Malware-Families](https://github.com/SentineLabs/XProtect-Malware-Families) by SentinelLABS: what Apple's codenames mean
- [Nunito](https://github.com/googlefonts/nunito) (SIL Open Font License): the website's letters

Everything else in Crow is licensed under the [GPL-3.0](LICENSE).
