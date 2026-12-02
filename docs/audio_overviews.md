# Commute audio from the reading notes

Turning each reading into a two-host conversation to listen to on the commute
blocks, using NotebookLM's Audio Overview. Free, and it does the job well
enough that writing a custom script generator was not worth the spend.

The notes are the source. Nothing here changes them.

## Make the files

```
python3 -I scripts/export_reading_notes.py
```

Writes `audio-sources/`, one `.txt` per reading, numbered in curriculum order.
36 files, about 114,000 words. The directory is gitignored — it is regenerable,
and the JSON stays the source of truth. Re-run it whenever the notes change.

## Make an overview

1. <https://notebooklm.google.com>, sign in, **New notebook**
2. Add **one** reading's `.txt` as a source
3. **Audio Overview** → **Customise** → paste the prompt below → **Generate**
4. Few minutes, then download

**One notebook per reading.** Audio Overview works across everything in a
notebook, so loading all 36 gives one shallow overview of the whole syllabus
rather than 36 useful ones.

**Except ethics.** Readings 19–28 run 737–1,742 words each, a quarter the size
of the rest. Ten separate two-minute episodes is a worse outcome than one
notebook holding all ten sources, which together come to about one normal
reading's length. Do those as a single notebook.

That leaves roughly 27 episodes: 26 single readings plus one ethics.

## The steering prompt

Audio Overview defaults to an upbeat general-audience register that skates
over exactly the distinctions Level 3 tests. Paste this into Customise:

> This is revision material for the CFA Level 3 exam. The listener is a
> candidate on a commute who already knows the vocabulary and wants the
> reasoning, not definitions. Prioritise what the exam actually tests: when one
> approach is chosen over another and why, the conditions that change the
> answer, and the mistakes candidates make. Where a formula matters, say what
> it means in words and what each input does — do not read algebra aloud. Stay
> concrete and use the worked figures in the source rather than inventing new
> ones. Do not simplify away a distinction to make it flow better.

The last sentence earns its place. Without it the hosts smooth over precisely
the edges that get marked.

## Getting them into the app

The Audio tab lists every episode in the app's iCloud folder, downloads one on
request, and gives the space back on demand. iCloud does the transferring; the
app only decides what to show.

**Name each file after the `.txt` it came from.** Keep the number and the slug
— `01-capital-market-expectations-part-1-framework-and-macro-consi.m4a` — and
the app shows that reading's full title, punctuation and all. A file named
anything else still appears and still plays; it just sorts after the syllabus
and reads as its own filename.

Two ways in, and the first is the one to use for a batch:

1. **From the Mac.** iCloud Drive → **CFA L3** → **Audio**, and drag them in.
2. **On the device.** Audio tab → **Import audio**, which copies from Files
   into the same folder.

If **CFA L3** does not appear in iCloud Drive, that is expected on a device
whose container already existed before this feature: iOS reads the folder's
visibility settings when the container is first created, so it may take a
reinstall to show up. The import button exists so nothing depends on it.

In the list, each episode is in one of three states — in iCloud, downloading
with a percentage, or on the device with its size. **Remove** evicts the local
copy and leaves the episode listed, because clearing space on a phone should
not delete the file off the iPad as well.

Playback keeps going with the screen locked, shows on the lock screen, takes
the skip controls there, and remembers where you stopped — resuming a few
seconds early so an interrupted sentence starts again. 1×, 1.25× and 1.5×.
An episode you finished starts from the top next time rather than replaying
its last half-minute.

## Order to do them in

Follow the file numbering — it is curriculum order, Asset Allocation through to
the pathway readings. Alternatively do them a day or two ahead of whatever the
Plan tab has you studying, so the audio primes the reading rather than
repeating it.

## What this is and is not

It is commute familiarity: getting the shapes, the vocabulary and the shape of
the arguments into your ear while you cannot read or write.

It is not a source to learn from cold, and it is not revision that tests you.
Conversational AI audio is good at feeling engaging and noticeably worse at
precision, and constructed response punishes imprecision. The drills and the
item sets remain the things that actually check whether you know it.

Spot-check an episode against its reading occasionally. If the hosts state
something you do not recognise, trust the notes.

## A note on the sources

The notes are derived from CFA Institute curriculum material. Uploading them
to NotebookLM puts that material on Google's servers. That is a judgement
call, recorded here so it is a decision rather than an accident.
