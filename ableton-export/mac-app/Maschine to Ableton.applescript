-- Double-click app:
--   Get from Maschine:    fetches the Ableton exports from the Maschine+ and offers to open them in Live
--   Send to Maschine:     sends a Live set's changed notes and arrangement back into the open Maschine project
--   Fix Missing Samples:  finds the samples Maschine projects can't locate and points the projects at them

on run
	set GetItem to "Get from Maschine – copy new Ableton exports to this Mac"
	set SendItem to "Send to Maschine – put a Live set's notes and arrangement back into the open project"
	set FixItem to "Fix Missing Samples – find the samples Maschine projects can't locate"
	set Picked to choose from list {GetItem, SendItem, FixItem} with title "Maschine to Ableton" with prompt "What do you want to do?" default items {GetItem} OK button name "Go"
	if Picked is false then return
	set Picked to item 1 of Picked
	if Picked is GetItem then
		fetchExports()
	else if Picked is SendItem then
		sendToMaschine()
	else
		fixSamples()
	end if
end run

on exportFolder()
	return (POSIX path of (path to music folder)) & "Ableton/User Library/Live Sets/Maschine Exports"
end exportFolder

-- lines "KIND<TAB>text" -> {kinds, texts}
on parseLines(ShellOutput)
	set Kinds to {}
	set Texts to {}
	set AppleScript's text item delimiters to tab
	repeat with OneLine in paragraphs of ShellOutput
		set LineParts to text items of (OneLine as text)
		if (count of LineParts) ≥ 2 then
			set end of Kinds to item 1 of LineParts
			set end of Texts to (items 2 thru -1 of LineParts) as text
		end if
	end repeat
	set AppleScript's text item delimiters to ""
	return {Kinds, Texts}
end parseLines

on joinLines(TheList)
	set AppleScript's text item delimiters to return
	set Joined to TheList as text
	set AppleScript's text item delimiters to ""
	return Joined
end joinLines

on fetchExports()
	set FetchScript to quoted form of POSIX path of (path to resource "fetch_exports.sh")
	set progress total steps to -1
	set progress description to "Fetching Ableton exports from the Maschine+…"
	set progress additional description to "This takes a few seconds per project."
	try
		set ShellOutput to do shell script FetchScript
	on error ErrText
		set ShellOutput to ErrText
	end try

	set {Kinds, Texts} to parseLines(ShellOutput)
	set FetchedNames to {}
	set FetchedPaths to {}
	set KeptNames to {}
	set ReplacedNames to {}
	set UpdatedTexts to {}
	set StaleNames to {}
	set NoteTexts to {}
	set SkippedCount to 0
	set ErrorTexts to {}
	repeat with i from 1 to count of Kinds
		set LineKind to item i of Kinds
		set LineText to item i of Texts
		if LineKind is "FETCHED" then
			set AppleScript's text item delimiters to tab
			set end of FetchedNames to text item 1 of LineText
			if (count of text items of LineText) ≥ 2 then set end of FetchedPaths to text item 2 of LineText
			set AppleScript's text item delimiters to ""
		else if LineKind is "UPDATED" then
			set AppleScript's text item delimiters to tab
			set end of UpdatedTexts to (text item 1 of LineText) & ": " & (text item 3 of LineText)
			set end of FetchedPaths to text item 2 of LineText
			set AppleScript's text item delimiters to ""
		else if LineKind is "REPLACED" then
			set AppleScript's text item delimiters to tab
			set end of ReplacedNames to text item 1 of LineText
			set end of FetchedPaths to text item 2 of LineText
			set AppleScript's text item delimiters to ""
		else if LineKind is "STALE" then
			set end of StaleNames to LineText
		else if LineKind is "NOTE" then
			set end of NoteTexts to "• " & LineText
		else if LineKind is "KEPT" then
			set end of KeptNames to LineText
		else if LineKind is "SKIPPED" then
			set SkippedCount to SkippedCount + 1
		else if LineKind is "ERROR" then
			set end of ErrorTexts to LineText
		end if
	end repeat

	set Message to ""
	if (count of FetchedNames) > 0 then
		set Message to "New from the Maschine:" & return & joinLines(FetchedNames)
	end if
	if (count of ReplacedNames) > 0 then
		if Message is not "" then set Message to Message & return & return
		set Message to Message & "New Maschine export replaced your Live set (your Live version is in Maschine Exports/Live Backups):" & return & joinLines(ReplacedNames)
		if (count of NoteTexts) > 0 then set Message to Message & return & joinLines(NoteTexts)
		set Message to Message & return & return & "If the set is open in Live, open it again from Live's browser and don't save the old one over it."
	end if
	if (count of UpdatedTexts) > 0 then
		if Message is not "" then set Message to Message & return & return
		set Message to Message & "New Maschine export brought into your Live set (arrangement, mixer and effects kept; a backup is in the project's Backup folder):" & return & joinLines(UpdatedTexts)
		if (count of NoteTexts) > 0 then set Message to Message & return & joinLines(NoteTexts)
		set Message to Message & return & return & "If the set is open in Live, open it again from Live's browser and don't save the old one over it."
	end if
	if Message is "" and (count of ErrorTexts) = 0 then
		set Message to "Nothing new: all " & SkippedCount & " exports are already on this Mac."
	end if
	if (count of StaleNames) > 0 then
		set Message to "⚠️ Saved on the Maschine after its last export, so the newest changes are not here yet:" & return & joinLines(StaleNames) & return & "Export again on the Maschine (File → EXPORT → ABLETON), then Get from Maschine." & return & return & Message
	end if
	if (count of KeptNames) > 0 then
		set Message to Message & return & return & "Your Live edits were kept as \"… (edited in Live <date>)\":" & return & joinLines(KeptNames)
	end if
	if (count of ErrorTexts) > 0 then set Message to Message & return & return & joinLines(ErrorTexts)

	if (count of FetchedPaths) > 0 then
		set Pressed to button returned of (display dialog Message buttons {"Show in Finder", "Done", "Open in Live"} default button "Open in Live" with title "Maschine to Ableton" with icon note)
		if Pressed is "Open in Live" then
			do shell script "open " & quoted form of (item 1 of FetchedPaths)
		else if Pressed is "Show in Finder" then
			do shell script "open " & quoted form of exportFolder()
		end if
	else
		set DialogIcon to note
		if (count of ErrorTexts) > 0 then set DialogIcon to caution
		set Pressed to button returned of (display dialog Message buttons {"Show in Finder", "Done"} default button "Done" with title "Maschine to Ableton" with icon DialogIcon)
		if Pressed is "Show in Finder" then do shell script "mkdir -p " & quoted form of exportFolder() & "; open " & quoted form of exportFolder()
	end if
end fetchExports

on sendToMaschine()
	set SendScript to quoted form of POSIX path of (path to resource "live_to_maschine.py")
	set StartFolder to exportFolder()
	do shell script "mkdir -p " & quoted form of StartFolder
	set SetFile to choose file with prompt "Choose the Live set to send to the Maschine (save it in Live first):" of type {"als", "com.ableton.live-set"} default location (POSIX file StartFolder)
	set SetPath to quoted form of POSIX path of SetFile

	set progress total steps to -1
	set progress description to "Comparing the Live set with the Maschine project…"
	set progress additional description to ""
	try
		set ShellOutput to do shell script "/usr/bin/python3 " & SendScript & " " & SetPath & " 2>&1"
	on error ErrText
		set ShellOutput to ErrText
	end try
	set {Kinds, Texts} to parseLines(ShellOutput)

	-- another project is open on the Maschine: offer to open the set's project
	repeat with i from 1 to count of Kinds
		if item i of Kinds is "OPEN" then
			set AppleScript's text item delimiters to tab
			set OpenParts to text items of (item i of Texts)
			set AppleScript's text item delimiters to ""
			set WantedName to item 1 of OpenParts
			set OpenName to item 2 of OpenParts
			set Question to "This Live set belongs to \"" & WantedName & "\", but the Maschine has \"" & OpenName & "\" open." & return & return & "Open \"" & WantedName & "\" on the Maschine?"
			if item 3 of OpenParts is "unsaved" then set Question to Question & return & return & "⚠️ \"" & OpenName & "\" has unsaved changes. They will be lost. To keep them, cancel and save on the Maschine first."
			display dialog Question buttons {"Cancel", "Open"} default button "Open" cancel button "Cancel" with title "Send to Maschine" with icon caution
			set progress description to "Opening \"" & WantedName & "\" on the Maschine…"
			try
				set ShellOutput to do shell script "/usr/bin/python3 " & SendScript & " " & SetPath & " --open 2>&1"
			on error ErrText
				set ShellOutput to ErrText
			end try
			set {Kinds, Texts} to parseLines(ShellOutput)
			exit repeat
		end if
	end repeat

	set PlanLines to {}
	set WarnLines to {}
	set ErrorTexts to {}
	set DoneLines to {}
	repeat with i from 1 to count of Kinds
		set LineKind to item i of Kinds
		if LineKind is "PLAN" then set end of PlanLines to "• " & item i of Texts
		if LineKind is "WARN" then set end of WarnLines to "• " & item i of Texts
		if LineKind is "ERROR" then set end of ErrorTexts to item i of Texts
		if LineKind is "NOTHING" then set end of DoneLines to item i of Texts
	end repeat
	if (count of Kinds) = 0 then set end of ErrorTexts to ShellOutput

	if (count of ErrorTexts) > 0 then
		display dialog joinLines(ErrorTexts) buttons {"OK"} default button "OK" with title "Send to Maschine" with icon caution
		return
	end if
	if (count of PlanLines) = 0 then
		set Message to joinLines(DoneLines)
		if (count of WarnLines) > 0 then set Message to Message & return & return & "Not sent:" & return & joinLines(WarnLines)
		display dialog Message buttons {"OK"} default button "OK" with title "Send to Maschine" with icon note
		return
	end if

	set Message to "This changes the project open on the Maschine:" & return & joinLines(PlanLines)
	if (count of WarnLines) > 0 then set Message to Message & return & return & "Not sent:" & return & joinLines(WarnLines)
	set Message to Message & return & return & "Nothing is saved: check it on the Maschine, then save. To go back, use Undo or reload the project without saving."
	set Pressed to button returned of (display dialog Message buttons {"Cancel", "Send"} default button "Send" cancel button "Cancel" with title "Send to Maschine" with icon note)

	set progress description to "Sending to the Maschine…"
	try
		set ShellOutput to do shell script "/usr/bin/python3 " & SendScript & " " & SetPath & " --apply 2>&1"
	on error ErrText
		set ShellOutput to ErrText
	end try
	set {Kinds, Texts} to parseLines(ShellOutput)
	set DoneLines to {}
	set ErrorTexts to {}
	repeat with i from 1 to count of Kinds
		if item i of Kinds is "DONE" then set end of DoneLines to "✓ " & item i of Texts
		if item i of Kinds is "ERROR" then set end of ErrorTexts to "✗ " & item i of Texts
	end repeat
	if (count of Kinds) = 0 then set end of ErrorTexts to ShellOutput
	if (count of ErrorTexts) > 0 then
		display dialog joinLines(DoneLines & ErrorTexts) & return & return & "Stopped. The steps marked ✓ are in the Maschine project; Undo there takes them back." buttons {"OK"} default button "OK" with title "Send to Maschine" with icon caution
	else
		display dialog "Sent to the Maschine:" & return & joinLines(DoneLines) & return & return & "The Maschine now shows the arrangement (Timeline, song clips). Save the project there when it is right." buttons {"OK"} default button "OK" with title "Send to Maschine" with icon note
	end if
end sendToMaschine

on relinkRun(Options)
	set RelinkScript to quoted form of POSIX path of (path to resource "relink_samples.py")
	try
		return do shell script "/usr/bin/python3 " & RelinkScript & " " & Options & " 2>&1"
	on error ErrText
		return ErrText
	end try
end relinkRun

on fixSamples()
	set progress total steps to -1
	set progress description to "Looking for missing samples on the Maschine…"
	set progress additional description to "Searching the whole Maschine takes about 3 minutes."
	set ShellOutput to relinkRun("")
	set {Kinds, Texts} to parseLines(ShellOutput)

	set SummaryLines to {}
	set DetailLines to {}
	set ErrorTexts to {}
	set NothingTexts to {}
	set PartialNames to {}
	set FixableCount to 0
	repeat with i from 1 to count of Kinds
		set LineKind to item i of Kinds
		set AppleScript's text item delimiters to tab
		set Parts to text items of (item i of Texts)
		set AppleScript's text item delimiters to ""
		if LineKind is "PROJECT" then
			set Missing to (item 2 of Parts) as integer
			set Fixable to (item 3 of Parts) as integer
			set FixableCount to FixableCount + Fixable
			set OneLine to "• " & item 1 of Parts & ": " & Fixable & " of " & Missing & " found"
			if Fixable < Missing then set OneLine to OneLine & " (" & (Missing - Fixable) & " not on the Maschine)"
			set end of SummaryLines to OneLine
			set end of DetailLines to "" & return & item 1 of Parts
		else if LineKind is "FIX" then
			set end of DetailLines to "  " & item 2 of Parts & return & "    → " & item 3 of Parts
		else if LineKind is "NOTFOUND" then
			set end of DetailLines to "  " & item 2 of Parts & return & "    → not on the Maschine"
		else if LineKind is "AMBIGUOUS" then
			set end of DetailLines to "  " & item 2 of Parts & return & "    → " & item 3 of Parts & " files with this name, none fits best: locate it on the Maschine"
		else if LineKind is "WARN" or LineKind is "ERROR" then
			set end of ErrorTexts to item 1 of Parts
		else if LineKind is "NOTHING" then
			set end of NothingTexts to item 1 of Parts
		else if LineKind is "PARTIAL" then
			set end of PartialNames to item 1 of Parts
		end if
	end repeat
	if (count of Kinds) = 0 then set end of ErrorTexts to ShellOutput

	if (count of SummaryLines) = 0 then
		if (count of ErrorTexts) > 0 then
			display dialog joinLines(ErrorTexts) buttons {"OK"} default button "OK" with title "Fix Missing Samples" with icon caution
		else
			display dialog joinLines(NothingTexts) buttons {"OK"} default button "OK" with title "Fix Missing Samples" with icon note
		end if
		return
	end if

	set Message to "Projects with missing samples:" & return & joinLines(SummaryLines)
	if (count of ErrorTexts) > 0 then set Message to Message & return & return & joinLines(ErrorTexts)
	if FixableCount = 0 then
		display dialog Message & return & return & "None of them is on the Maschine." buttons {"OK"} default button "OK" with title "Fix Missing Samples" with icon caution
		return
	end if
	if (count of PartialNames) > 0 then set Message to Message & return & return & "\"" & item 1 of PartialNames & "\" is open on the Maschine, loaded only partly. Fix reopens it there with the samples."
	set Message to Message & return & return & "Fix points these projects at the found samples. Nothing else in them changes, and the originals are backed up in Music > Maschine Relink Backups."
	set ReportFile to (POSIX path of (path to temporary items)) & "Missing Samples.txt"
	repeat
		set Pressed to button returned of (display dialog Message buttons {"Cancel", "Show Details", "Fix"} default button "Fix" cancel button "Cancel" with title "Fix Missing Samples" with icon note)
		if Pressed is "Fix" then exit repeat
		set ReportText to "Missing samples and where they were found" & return & joinLines(DetailLines) & return
		set FileRef to open for access (POSIX file ReportFile) with write permission
		set eof of FileRef to 0
		write ReportText to FileRef as «class utf8»
		close access FileRef
		do shell script "open -e " & quoted form of ReportFile
	end repeat

	set progress description to "Fixing the projects on the Maschine…"
	set progress additional description to ""
	set ShellOutput to relinkRun("--apply")
	set {Kinds, Texts} to parseLines(ShellOutput)
	set DoneLines to {}
	set OpenNames to {}
	set ErrorTexts to {}
	set BackupFolder to ""
	repeat with i from 1 to count of Kinds
		set LineKind to item i of Kinds
		set AppleScript's text item delimiters to tab
		set Parts to text items of (item i of Texts)
		set AppleScript's text item delimiters to ""
		if LineKind is "FIXED" then set end of DoneLines to "✓ " & item 1 of Parts & ": " & item 2 of Parts & " samples relinked"
		if LineKind is "RELOADED" then set end of DoneLines to "  " & item 1 of Parts & " was reloaded on the Maschine"
		if LineKind is "OPEN" then set end of OpenNames to item 1 of Parts
		if LineKind is "BACKUP" then set BackupFolder to item 1 of Parts
		if LineKind is "WARN" or LineKind is "ERROR" then set end of ErrorTexts to "✗ " & item 1 of Parts
	end repeat
	if (count of Kinds) = 0 then set end of ErrorTexts to ShellOutput
	set Message to joinLines(DoneLines & ErrorTexts)
	if (count of OpenNames) > 0 then set Message to Message & return & return & "Open them on the Maschine as usual; it finds the samples now."
	if BackupFolder is not "" then
		set Pressed to button returned of (display dialog Message buttons {"Show Backups", "OK"} default button "OK" with title "Fix Missing Samples" with icon note)
		if Pressed is "Show Backups" then do shell script "open " & quoted form of BackupFolder
	else
		display dialog Message buttons {"OK"} default button "OK" with title "Fix Missing Samples" with icon caution
	end if
end fixSamples
