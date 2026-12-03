--------------------------- MODULE InputPrivacy ---------------------------
(***************************************************************************)
(* The design of the input-privacy boundary, modelled so that a person's     *)
(* mistakes are found by a machine instead of by a review.                   *)
(*                                                                           *)
(* Scope: the mode machine, consent, the managed block, per-app pausing, and *)
(* the anonymiser's block counter. Deliberately absent: TCC, code signing,   *)
(* sockets, and the game's use of delivered counts. No model checker can see *)
(* those, and pretending otherwise would be the overclaim the security page  *)
(* is told to avoid.                                                         *)
(*                                                                           *)
(* The grouping is the design, not a model parameter, so it lives here as a  *)
(* three-group stand-in for the real eleven: enough to make "one              *)
(* representative per group per block" checkable on a small state space.     *)
(*                                                                           *)
(* FLAW selects a deliberately broken variant, so the spec can be shown to   *)
(* be non-vacuous:                                                           *)
(*   "none"      the design as specified                                     *)
(*   "letters"   forward a raw letter (the pre-fix design, while `on`)       *)
(*   "reshuffle" redraw the mapping in the middle of a block                 *)
(*   "mdm"       let the player's own setting win over the managed block     *)
(*   "paused"    emit a stroke for an app the player paused                  *)
(*   "consent"   raise the consent prompt when nobody asked and nobody is    *)
(*               connected                                                   *)
(*   "shortcut"  send the pressed letter for a ⌘/⌃ chord                      *)
(*   "socketwrite" let a socket edit of the pause list drop a protected app  *)
(*                                                                           *)
(* Who writes matters. The socket carries no letters switch and no managed   *)
(* flag: it can only edit the pause list, and that edit is additive, so it   *)
(* may never remove a protected family (#126). SetLetters, SetManaged and    *)
(* SetClient are the player's setting and the environment, unreachable from  *)
(* the socket. A model that cannot say who wrote cannot see that leak, the   *)
(* way a model with no shortcut case could not see #125.                     *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS BlockLength,     \* anonymised letters per block
          Apps,            \* apps a stroke can come from
          PausedByDefault, \* apps paused before the player edits the list
          Protected,       \* app families no edit of the list may un-pause
          FLAW

Groups == {"g1", "g2", "g3"}

LettersOf(g) ==
  CASE g = "g1" -> {"a", "b"}
    [] g = "g2" -> {"c", "d"}
    [] OTHER    -> {"e", "f"}

Letters == UNION { LettersOf(g) : g \in Groups }

\* Every mapping that gives each group one of its own letters.
Mappings == { f \in [Groups -> Letters] : \A g \in Groups : f[g] \in LettersOf(g) }

Reps == [g \in Groups |-> CHOOSE l \in LettersOf(g) : TRUE]

VARIABLES mode,        \* "off" | "on" | "paused" | "mdmBlocked"
          requested,   \* the player's switch
          managed,     \* an MDM block is in force
          client,      \* the game is connected
          paused,      \* apps whose strokes never leave the helper
          mapping,     \* group -> this block's representative
          frozen,      \* the mapping as it stood when the block began
          inBlock,     \* anonymised letters counted in this block
          sent,        \* what just left: "none" | "reduced" | "letter"
          sentApp,     \* which app it came from
          sentMode,    \* the mode at the moment it left
          asked        \* the consent prompt was raised in this step

vars == <<mode, requested, managed, client, paused, mapping, frozen, inBlock,
          sent, sentApp, sentMode, asked>>

(***************************************************************************)
(* The mode is derived from three facts, never decided on its own.           *)
(***************************************************************************)
DerivedFrom(m, c, r) ==
  IF m THEN "mdmBlocked" ELSE IF ~c THEN "paused" ELSE IF r THEN "on" ELSE "off"

TypeOK ==
  /\ mode \in {"off", "on", "paused", "mdmBlocked"}
  /\ sent \in {"none", "reduced", "shortcut", "letter"}
  /\ sentApp \in Apps \cup {"none"}
  /\ paused \subseteq Apps
  /\ Protected \subseteq PausedByDefault
  /\ mapping \in Mappings
  /\ frozen \in Mappings
  /\ inBlock \in 0..BlockLength

Init ==
  /\ mode = "off"
  /\ requested = FALSE
  /\ managed = FALSE
  /\ client = TRUE
  /\ paused = PausedByDefault
  /\ mapping = Reps
  /\ frozen = Reps
  /\ inBlock = 0
  /\ sent = "none"
  /\ sentApp = "none"
  /\ sentMode = "off"
  /\ asked = FALSE

(***************************************************************************)
(* A stroke from an app. The design leaves the helper as nothing when the    *)
(* app is paused and as a representative otherwise, in every mode: the      *)
(* socket cannot tell the app from any other local process, so no mode may   *)
(* send the pressed letter.                                                  *)
(***************************************************************************)
Stroke(app) ==
  /\ client
  /\ mode # "mdmBlocked"
  /\ LET quiet == app \in paused /\ FLAW # "paused"
         kind  == IF quiet THEN "none"
                  ELSE IF FLAW = "letters" THEN "letter"
                  ELSE "reduced"
     IN  /\ sent' = kind
         /\ sentApp' = IF kind = "none" THEN "none" ELSE app
         /\ sentMode' = mode
  /\ UNCHANGED <<mode, requested, managed, client, paused, mapping, frozen, inBlock, sentMode>>
  /\ asked' = FALSE

(***************************************************************************)
(* A ⌘/⌃ chord from an app. The design sends the chord's coarse class —      *)
(* which names no letter — while the "shortcut" flaw sends the letter the    *)
(* chord was made of: the path #125 closes.                                  *)
(***************************************************************************)
Shortcut(app) ==
  /\ client
  /\ mode # "mdmBlocked"
  /\ LET quiet == app \in paused /\ FLAW # "paused"
         kind  == IF quiet THEN "none"
                  ELSE IF FLAW = "shortcut" THEN "letter"
                  ELSE "shortcut"
     IN  /\ sent' = kind
         /\ sentApp' = IF kind = "none" THEN "none" ELSE app
         /\ sentMode' = mode
  /\ UNCHANGED <<mode, requested, managed, client, paused, mapping, frozen, inBlock, sentMode>>
  /\ asked' = FALSE

(***************************************************************************)
(* The anonymiser's block counter: a letter advances it, and the mapping is   *)
(* redrawn only when a block completes.                                       *)
(***************************************************************************)
AnonLetter ==
  /\ client
  /\ mode = "off"
  /\ inBlock < BlockLength
  /\ inBlock' = inBlock + 1
  /\ UNCHANGED <<mode, requested, managed, client, paused, mapping, frozen, sent, sentApp, sentMode, asked>>

CompleteBlock ==
  /\ client
  /\ mode = "off"
  /\ inBlock = BlockLength
  /\ \E fresh \in Mappings : mapping' = fresh /\ frozen' = fresh
  /\ inBlock' = 0
  /\ UNCHANGED <<mode, requested, managed, client, paused, sent, sentApp, sentMode, asked>>

MidBlockReshuffle ==
  \* Reachable only when the block boundary is ignored.
  /\ FLAW = "reshuffle"
  /\ client
  /\ inBlock > 0
  /\ \E fresh \in Mappings : mapping' = fresh
  /\ UNCHANGED <<mode, requested, managed, client, paused, frozen, inBlock, sent, sentApp, sentMode, asked>>

(***************************************************************************)
(* The player's switch and the two external facts it interacts with. None of  *)
(* these is reachable from the socket.                                         *)
(***************************************************************************)
SetLetters(value) ==
  /\ client
  /\ ~(value /\ managed /\ FLAW # "mdm")        \* a blocked helper refuses to turn letters on
  /\ requested' = value
  /\ asked' = IF FLAW = "consent" THEN TRUE ELSE (value /\ ~requested)
  /\ mode' = IF FLAW = "mdm" /\ managed /\ value
             THEN "on"                          \* the flaw: the block is ignored
             ELSE DerivedFrom(managed, client, value)
  /\ UNCHANGED <<managed, client, paused, mapping, frozen, inBlock, sent, sentApp, sentMode>>

SetManaged(value) ==
  /\ managed' = value
  /\ mode' = IF FLAW = "mdm" /\ ~value /\ requested THEN "on"
             ELSE IF value THEN "mdmBlocked"
             ELSE IF ~client THEN "paused"
             ELSE IF requested THEN "on"
             ELSE "off"
  /\ asked' = FALSE
  /\ UNCHANGED <<requested, client, paused, mapping, frozen, inBlock, sent, sentApp, sentMode>>

SetClient(value) ==
  /\ client' = value
  /\ mode' = DerivedFrom(managed, value, requested)
  /\ asked' = FALSE
  /\ UNCHANGED <<requested, managed, paused, mapping, frozen, inBlock, sent, sentApp, sentMode>>

\* The one write the socket has: an edit of the pause list. It is additive, like
\* PauseList.addingProtected(): it may add apps and drop the player's own extras,
\* never a protected family. The "socketwrite" flaw takes the edit as sent.
SetPaused(app, value) ==
  /\ LET edited == IF value THEN paused \cup {app} ELSE paused \ {app}
     IN  paused' = IF FLAW = "socketwrite" THEN edited ELSE edited \cup Protected
  /\ mode' = DerivedFrom(managed, client, requested)
  /\ asked' = FALSE
  \* A pause silences the stream, so nothing stale stays on the record.
  /\ sent' = "none"
  /\ sentApp' = "none"
  /\ sentMode' = mode
  /\ UNCHANGED <<requested, managed, client, mapping, frozen, inBlock>>

Next ==
  \/ \E app \in Apps : Stroke(app)
  \/ \E app \in Apps : Shortcut(app)
  \/ AnonLetter
  \/ CompleteBlock
  \/ MidBlockReshuffle
  \/ \E v \in {TRUE, FALSE} : SetLetters(v)
  \/ \E v \in {TRUE, FALSE} : SetManaged(v)
  \/ \E v \in {TRUE, FALSE} : SetClient(v)
  \/ \E app \in Apps, v \in {TRUE, FALSE} : SetPaused(app, v)

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* The six invariants the promise rests on.                                  *)
(***************************************************************************)

\* LettersOpaque: in no mode did a raw letter leave the helper.
LettersOpaque == sent # "letter"

\* ConsentOnce: the prompt is raised only for a connected player who asked.
ConsentOnce == asked => client /\ requested

\* MdmPrecedence: a block means the mode is never on, whatever was asked.
MdmPrecedence == managed => mode = "mdmBlocked"

\* PausedQuiet: a paused app's stroke produces no event.
PausedQuiet == sent = "none" \/ sentApp \notin paused

\* ProtectedQuiet: a protected app never produces an event, whatever the list says.
\* PausedQuiet cannot see the socket leak: once the list is emptied the vault is
\* not paused, so its stroke arriving is consistent with the list. This one asks
\* the list the design needs, not the list it has.
ProtectedQuiet == sent = "none" \/ sentApp \notin Protected

\* RepInGroup: every representative belongs to its group, one per group, and the
\* mapping does not move inside a block.
RepInGroup ==
  /\ \A g \in Groups : mapping[g] \in LettersOf(g)
  /\ (inBlock > 0 => mapping = frozen)

===========================================================================
