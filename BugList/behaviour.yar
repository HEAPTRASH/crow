/*
  What malware does, whatever file it came from. Crow turns each new program into a few lines of text and checks them here:

      command: osascript -l JavaScript
      input: pipe
      parent: -zsh
      with: curl -fsSL https://example.com/x      (whoever feeds that pipe, one line each)

  "name" and "what" are shown to the user. A match only pauses the program, so the user has the last word.

  Judge a program by what it is, never by text it carries. Searches, tests and coding agents have all of these commands
  in their own command lines, and pausing them freezes someone's work. So every rule starts from "command:" and expects
  the program itself there, or a shell whose very first word is the bad command.
*/

rule Script_From_Internet
{
  meta:
    name = "Script from the internet"
    what = "It runs commands straight from the internet, without saving a file you could check"
  strings:
    $typed   = /(curl|wget) [^\n|]{0,400}\|\s*(\S*\/)?osascript/
    $bare    = /\ncommand: (\S*\/)?osascript( -l \w{1,12})?( -)?\n/
    $pipe    = "\ninput: pipe\n"
    $fetch   = /\nwith: (\S*\/)?(curl|wget) /
    $by_hand = /\nparent: -?(\S*\/)?(ba|z|da|k)?sh( -\w{1,8}){0,3}\n/
  condition:
    $bare and $pipe and ($typed or $fetch or $by_hand)
}

rule Fake_Password_Window
{
  meta:
    name = "Fake password window"
    what = "It asks for your password in a window that doesn’t come from macOS"
  strings:
    $hidden = /\ncommand: (\S*\/)?osascript [^\n]{0,8000}hidden answer/ nocase
    $word   = /\ncommand: (\S*\/)?osascript [^\n]{0,8000}password/ nocase
  condition:
    all of them
}

rule Password_Check
{
  meta:
    name = "Password check"
    what = "It tests whether a password is really yours, which password thieves do"
  strings:
    $itself = /\ncommand: ((\S*\/)?(ba|z|da|k)?sh -\w{0,3}c )?(\S*\/)?dscl \S{1,40} -?authonly /
    $script = /\ncommand: (\S*\/)?osascript [^\n]{0,4000}do shell script[^\n]{0,400}dscl \S{1,40} -?authonly /
  condition:
    any of them
}

rule Hidden_Commands
{
  meta:
    name = "Hidden commands"
    what = "Its commands were scrambled so you can’t see what they do"
  strings:
    $bare  = /\ncommand: (\S*\/)?((ba|z|da|k)?sh|osascript)( -l \w{1,12})?( -\w{0,8})?\n/
    $pipe  = "\ninput: pipe\n"
    $typed = /base64 (-d|-D|--decode)[^\n]{0,80}\|\s*(\S*\/)?(bash|zsh|sh|osascript)\b/
    $feeds = /\nwith: (\S*\/)?base64 (-d|-D|--decode)/
    $eval  = /\ncommand: (\S*\/)?(ba|z|da|k)?sh -\w{0,3}c eval "?\$\([^\n)]{0,8000}base64 (-d|-D|--decode)/
  condition:
    ($bare and $pipe and ($typed or $feeds)) or $eval
}

rule Sneaky_Download
{
  meta:
    name = "Sneaky download"
    what = "It downloads a program and switches off the macOS safety check for it"
  strings:
    $a = /\ncommand: (\S*\/)?(ba|z|da|k)?sh -\w{0,3}c (curl|wget) [^\n]{1,600}xattr (-c|-cr|-rc|-d|-dr|-rd) [^\n]{1,300}chmod (\+x|[0-7]{3,4}) /
    $b = /\ncommand: (\S*\/)?(ba|z|da|k)?sh -\w{0,3}c (curl|wget) [^\n]{1,600}chmod (\+x|[0-7]{3,4}) [^\n]{1,300}xattr (-c|-cr|-rc|-d|-dr|-rd) /
  condition:
    any of them
}

rule Password_Thief
{
  meta:
    name = "Password thief"
    what = "It copies the file where macOS keeps your passwords"
  strings:
    $copy   = /\ncommand: (\S*\/)?(cp|mv|ditto|zip|tar|cat|rsync|curl) [^\n]{0,2000}login\.keychain-db/
    $script = /\ncommand: (\S*\/)?osascript [^\n]{0,8000}login\.keychain-db/
    $loot1  = "Cookies.binarycookies"
    $loot2  = "Login Data"
    $loot3  = "NoteStore.sqlite"
    $loot4  = "Local Extension Settings"
  condition:
    $copy or ($script and any of ($loot*))
}
