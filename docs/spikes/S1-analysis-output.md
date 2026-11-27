# S1 analysis of `/Users/me/Dev/ledge/spikes/S1/out`

63 hook events, 1 KILLED markers, 12 scenarios, 13 observations.

3 events outside any scenario window (e.g. step 0): SessionStart, Stop, UserPromptSubmit

## Timeline per scenario (t relative to scenario start)

### Scenario B  (mode `none`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.72s | UserPromptSubmit |  | 1795726383523340032-UserPromptSubmit.json |
| +   2.67s | PreToolUse | tool=Bash | 1795726385468120064-PreToolUse.json |
| +   2.69s | PermissionRequest | tool=Bash; completed after 63 ms (exit 0, emitted nothing(exit0)) | 1795726385489212928-PermissionRequest.json |
| +   9.53s | Stop |  | 1795726392328219904-Stop.json |
| +  14.75s | OBS | tool_ran=yes dialog_during_hook=yes answered=yes answered_key=1 claude_said=nothing hook-related shown source=agent-pty | 1795726397553826048-OBS-B |

### Scenario C  (mode `sleep:20`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.79s | UserPromptSubmit |  | 1795726405976550144-UserPromptSubmit.json |
| +   2.43s | PreToolUse | tool=Bash | 1795726407613605888-PreToolUse.json |
| +   2.44s | PermissionRequest | tool=Bash; completed after 20091 ms (exit 0, emitted nothing(exit0)) | 1795726407625103104-PermissionRequest.json |
| +   8.40s | OBS | tool_ran=no dialog_during_hook=yes answered=yes answered_key=1 source=agent-pty | 1795726413587982848-OBS-C |
| +   9.89s | Stop |  | 1795726415072797952-Stop.json |

### Scenario D  (mode `sleep:20`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.82s | UserPromptSubmit |  | 1795726457335410944-UserPromptSubmit.json |
| +   2.54s | PreToolUse | tool=Bash | 1795726459059602944-PreToolUse.json |
| +   2.55s | PermissionRequest | tool=Bash; completed after 20066 ms (exit 0, emitted nothing(exit0)) | 1795726459067881984-PermissionRequest.json |
| +   8.59s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726465108349184-Notification.json |
| +  32.34s | Stop |  | 1795726488856730112-Stop.json |
| +  38.29s | OBS | tool_ran=yes dialog_during_hook=yes dialog_after_hook=yes answered=yes answered_key=1 claude_said=dialog stayed up the whole 26 s, also after the 20 s hook ended; answered with 1 afterwards and the tool ran source=agent-pty | 1795726494808067072-OBS-D |

### Scenario E  (mode `allow`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.70s | UserPromptSubmit |  | 1795726500152772864-UserPromptSubmit.json |
| +   2.46s | PreToolUse | tool=Bash | 1795726501920082176-PreToolUse.json |
| +   2.47s | PermissionRequest | tool=Bash; completed after 63 ms (exit 0, emitted allow-json) | 1795726501928577792-PermissionRequest.json |
| +   3.91s | Stop |  | 1795726503364683008-Stop.json |
| +   9.95s | OBS | tool_ran=yes dialog_during_hook=no claude_said=tool ran without a dialog source=agent-pty | 1795726509409785088-OBS-E |
| +  15.69s | OBS | tool_ran=yes dialog_during_hook=no claude_said=transcript line: 'Allowed by PermissionRequest hook'; tool ran with no dialog source=agent-pty | 1795726515146603008-OBS-E |

### Scenario F  (mode `deny`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.67s | UserPromptSubmit |  | 1795726515947899136-UserPromptSubmit.json |
| +   2.37s | PreToolUse | tool=Bash | 1795726517652091136-PreToolUse.json |
| +   2.38s | PermissionRequest | tool=Bash; completed after 63 ms (exit 0, emitted deny-json) | 1795726517663781888-PermissionRequest.json |
| +   4.78s | Stop |  | 1795726520063239168-Stop.json |
| +  14.82s | OBS | tool_ran=no dialog_during_hook=no claude_said=transcript: 'Denied by PermissionRequest hook'. Claude quoted: A hook returned LEDGE-S1-DENY-MARKER: denied by the S1 probe hook, not by the user source=agent-pty | 1795726530099009024-OBS-F |

### Scenario G  (mode `deny-interrupt`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.65s | UserPromptSubmit |  | 1795726530873106944-UserPromptSubmit.json |
| +   2.95s | PreToolUse | tool=Bash | 1795726533174355968-PreToolUse.json |
| +   2.96s | PermissionRequest | tool=Bash; completed after 63 ms (exit 0, emitted deny-interrupt-json) | 1795726533184283904-PermissionRequest.json |
| +  16.46s | OBS | tool_ran=no dialog_during_hook=no turn_stopped=yes claude_said=Bash(...) then 'Interrupted · What should Claude do instead?'; no further assistant text for 10 s; deny marker text not shown source=agent-pty | 1795726546682807040-OBS-G |

### Scenario H  (mode `exit1`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.68s | UserPromptSubmit |  | 1795726547577977856-UserPromptSubmit.json |
| +   2.18s | PreToolUse | tool=Bash | 1795726549082375168-PreToolUse.json |
| +   2.20s | PermissionRequest | tool=Bash; completed after 70 ms (exit 1, emitted stderr+exit1) | 1795726549094355968-PermissionRequest.json |
| +   8.24s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726555134455040-Notification.json |
| +  17.73s | Stop |  | 1795726564632489984-Stop.json |
| +  31.39s | OBS | tool_ran=yes dialog_during_hook=yes answered=yes answered_key=1 claude_said=normal dialog; no hook-error text or stderr line visible on screen or in stream source=agent-pty | 1795726578290313984-OBS-H |

### Scenario I  (mode `exit2`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.68s | UserPromptSubmit |  | 1795726579102999808-UserPromptSubmit.json |
| +   3.10s | PreToolUse | tool=Bash | 1795726581521011200-PreToolUse.json |
| +   3.10s | PermissionRequest | tool=Bash; completed after 63 ms (exit 2, emitted stderr+exit2) | 1795726581529742848-PermissionRequest.json |
| +   9.13s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726587559873024-Notification.json |
| +  12.25s | Stop |  | 1795726590679649024-Stop.json |
| +  17.15s | OBS | tool_ran=yes dialog_during_hook=yes answered=yes answered_key=1 claude_said=normal dialog; no stderr text or hook-error line shown source=agent-pty | 1795726595572784896-OBS-I |
| +  21.89s | SessionEnd |  | 1795726600311766016-SessionEnd.json |

### Scenario J  (mode `sleep:20`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.41s | SessionStart |  | 1795726610829387776-SessionStart.json |
| +   7.05s | UserPromptSubmit |  | 1795726617470228992-UserPromptSubmit.json |
| +   9.25s | PreToolUse | tool=Bash | 1795726619669789184-PreToolUse.json |
| +   9.26s | PermissionRequest | tool=Bash; KILLED-TERM after 10016 ms | 1795726619685459968-PermissionRequest.json |
| +  15.30s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726625718939904-Notification.json |
| +  39.32s | Stop |  | 1795726649740029184-Stop.json |
| +  43.43s | OBS | tool_ran=yes dialog_during_hook=yes dialog_after_hook=yes answered=yes answered_key=1 claude_said=dialog visible from ~3 s through 25.5 s, tool not run or denied on its own; answered 1 after 25 s and the tool ran source=agent-pty | 1795726653848414976-OBS-J |
| +  48.74s | SessionEnd |  | 1795726659157761024-SessionEnd.json |
| +  77.87s | SessionStart |  | 1795726688286703104-SessionStart.json |

### Scenario X1  (mode `sleep:12:allow`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.79s | UserPromptSubmit |  | 1795726694814955008-UserPromptSubmit.json |
| +   2.74s | PreToolUse | tool=Bash | 1795726696768286976-PreToolUse.json |
| +   2.75s | PermissionRequest | tool=Bash; completed after 12095 ms (exit 0, emitted allow-json) | 1795726696784499968-PermissionRequest.json |
| +   8.79s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726702823012096-Notification.json |
| +  17.09s | Stop |  | 1795726711116584960-Stop.json |
| +  22.38s | OBS | tool_ran=yes dialog_during_hook=yes answered=no claude_said=dialog visible 3-14 s; at ~14 s hook allow dismissed the dialog on its own, transcript 'Allowed by PermissionRequest hook', tool ran source=agent-pty extra=yes | 1795726716413427968-OBS-X1 |

### Scenario X2  (mode `sleep:12:deny`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.77s | UserPromptSubmit |  | 1795726717324307968-UserPromptSubmit.json |
| +   2.61s | PreToolUse | tool=Bash | 1795726719165072896-PreToolUse.json |
| +   2.61s | PermissionRequest | tool=Bash; completed after 12095 ms (exit 0, emitted deny-json) | 1795726719173250816-PermissionRequest.json |
| +   8.65s | Notification | notification_type=permission_prompt; message="Claude needs your permission" | 1795726725204154112-Notification.json |
| +  16.89s | Stop |  | 1795726733446532096-Stop.json |
| +  23.56s | OBS | tool_ran=no dialog_during_hook=yes answered=no claude_said=at ~14 s hook deny dismissed the dialog; Denied by PermissionRequest hook; Claude quoted marker source=agent-pty extra=yes | 1795726740119350016-OBS-X2 |
| +  24.27s | SessionEnd |  | 1795726740824101888-SessionEnd.json |
| + 293.35s | SessionStart |  | 1795727009909917952-SessionStart.json |

### Scenario X3  (mode `sleep:15:deny`)

| t | event | detail | evidence |
|---|---|---|---|
| +   0.78s | UserPromptSubmit |  | 1795727016451181824-UserPromptSubmit.json |
| +   2.76s | PreToolUse | tool=Bash | 1795727018436183808-PreToolUse.json |
| +   2.79s | PermissionRequest | tool=Bash; completed after 15097 ms (exit 0, emitted deny-json) | 1795727018458244096-PermissionRequest.json |
| +  10.42s | Stop |  | 1795727026091208960-Stop.json |
| +  34.38s | OBS | tool_ran=yes dialog_during_hook=yes answered=yes answered_key=1 claude_said=answered 1 at 8.4 s; tool ran; hook deny returned at ~15 s after the answer produced no visible effect (no marker, no denial line, turn already finished) source=agent-pty extra=yes | 1795727050052228096-OBS-X3 |
| +  35.09s | SessionEnd |  | 1795727050762507008-SessionEnd.json |


## Answer table (paste into docs/spikes/S1-permission-request.md)

| Q | Question | Answer | Evidence (file in spikes/S1/out/) |
|---|---|---|---|
| 1 | Terminal dialog shows while hook pending (sleep:20)? | HUMAN: yes | 1795726405183880192-SCENARIO-C |
| 2 | mode none: normal dialog appears? anything in transcript? | HUMAN: dialog=yes, tool_ran=yes, claude_said=nothing hook-related shown; AUTO: probe completed after 63 ms (exit 0, emitted nothing(exit0)) | 1795726382800257024-SCENARIO-B |
| 3a | allow: tool runs with no dialog? | HUMAN: dialog=no, tool_ran=yes; AUTO: probe completed after 63 ms (exit 0, emitted allow-json) | 1795726499456235008-SCENARIO-E |
| 3b | deny: Claude receives message? | HUMAN: dialog=no, tool_ran=no, claude_said=transcript: 'Denied by PermissionRequest hook'. Claude quoted: A hook returned LEDGE-S1-DENY-MARKER: denied by the S1 probe hook, not by the user (look for LEDGE-S1-DENY-MARKER); AUTO: probe completed after 63 ms (exit 0, emitted deny-json) | 1795726515281202176-SCENARIO-F |
| 3c | deny+interrupt:true stops the turn? | HUMAN: dialog=no, tool_ran=no, turn_stopped=yes, claude_said=Bash(...) then 'Interrupted · What should Claude do instead?'; no further assistant text for 10 s; deny marker text not shown; AUTO: probe completed after 63 ms (exit 0, emitted deny-interrupt-json) | 1795726530227510016-SCENARIO-G |
| 4 | Hook killed when user answers in terminal (which signal)? | AUTO: probe NOT killed; ran to completion after 20091 ms (you answered earlier than that; obs at +   8.40s) | 1795726407625103104-PermissionRequest.end |
| 1b/2b | sleep:20 then exit 0 empty, user never answers: dialog after hook ends? | HUMAN: dialog_during_hook=yes, dialog_after_hook=yes, tool_ran=yes; AUTO: probe completed after 20066 ms (exit 0, emitted nothing(exit0)) | 1795726456516817920-SCENARIO-D |
| 2c | exit 1 (non-blocking error): falls through to dialog? | HUMAN: dialog=yes, tool_ran=yes, claude_said=normal dialog; no hook-error text or stderr line visible on screen or in stream | 1795726546898528000-SCENARIO-H |
| 2d | exit 2 without decision: falls through to dialog? | HUMAN: dialog=yes, tool_ran=yes, claude_said=normal dialog; no stderr text or hook-error line shown | 1795726578425449984-SCENARIO-I |
| 5 | settings timeout(10) < sleep(20): dialog afterwards? probe fate? | AUTO: probe KILLED-TERM after 10016 ms; HUMAN: dialog_during_hook=yes, dialog_after_hook=yes, tool_ran=yes | 1795726629702158848-KILLED-TERM |
| 6 | claude found by walking ppid? tty? TERM_PROGRAM? | AUTO: claude found by ppid-walk: pid 82118 via ps comm basename=claude; chain 82136(bash,s3) > 82118(claude,ttys002) > 82095(python3,s3); first real tty `s3`; TERM_PROGRAM=`Apple_Terminal`; TERM_SESSION_ID=`D2D8BE74-29D5-4CE3-ABD8-C45E28D67353`; exe: claude_candidate_pid=82118 exe_path=/Users/me/.local/share/claude/versions/2.1.332. WARNING: proc_pidpath basename is `2.1.332`, not `claude`: the shim must match argv[0]/ps comm, or the path, not the exe basename. | 1795726359438302976-SessionStart.ancestors.txt |
| 7 | Event order with async hooks (inversions?) | AUTO: B: in order (UserPromptSubmit@+   0.72s < PreToolUse@+   2.67s < PermissionRequest@+   2.69s < Stop@+   9.53s) / C: in order (UserPromptSubmit@+   0.79s < PreToolUse@+   2.43s < PermissionRequest@+   2.44s < Stop@+   9.89s) / D: in order (UserPromptSubmit@+   0.82s < PreToolUse@+   2.54s < PermissionRequest@+   2.55s < Notification@+   8.59s < Stop@+  32.34s) / E: in order (UserPromptSubmit@+   0.70s < PreToolUse@+   2.46s < PermissionRequest@+   2.47s < Stop@+   3.91s) / F: in order (UserPromptSubmit@+   0.67s < PreToolUse@+   2.37s < PermissionRequest@+   2.38s < Stop@+   4.78s) / G: in order (UserPromptSubmit@+   0.65s < PreToolUse@+   2.95s < PermissionRequest@+   2.96s) / H: in order (UserPromptSubmit@+   0.68s < PreToolUse@+   2.18s < PermissionRequest@+   2.20s < Notification@+   8.24s < Stop@+  17.73s) / I: in order (UserPromptSubmit@+   0.68s < PreToolUse@+   3.10s < PermissionRequest@+   3.10s < Notification@+   9.13s < Stop@+  12.25s) / J: in order (UserPromptSubmit@+   7.05s < PreToolUse@+   9.25s < PermissionRequest@+   9.26s < Notification@+  15.30s < Stop@+  39.32s) / X1: in order (UserPromptSubmit@+   0.79s < PreToolUse@+   2.74s < PermissionRequest@+   2.75s < Notification@+   8.79s < Stop@+  17.09s) / X2: in order (UserPromptSubmit@+   0.77s < PreToolUse@+   2.61s < PermissionRequest@+   2.61s < Notification@+   8.65s < Stop@+  16.89s) / X3: in order (UserPromptSubmit@+   0.78s < PreToolUse@+   2.76s < PermissionRequest@+   2.79s < Stop@+  10.42s) | timeline above |
| 8 | Notification payload / type at ~6 s | AUTO: D: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" / H: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" / I: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" / J: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" / X1: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" / X2: type=`permission_prompt` at +6.0s vs PermissionRequest; payload keys ['hook_event_name', 'message', 'notification_type', 'prompt_id', 'scratchpad_dir']; message="Claude needs your permission" | *-Notification.json |

## Decision rule (SUGGESTION: verify against the table, then write the final choice into the doc)

NO RULE MATCHES EXACTLY: dialog shows during hook but the hook is NOT killed when answered in the terminal. Long-poll still works for Ledge-side decisions, but `resolvedElsewhere` cannot be inferred from connection close (use PostToolUse/Notification or poll the tool result instead). Escalate to orchestrator.

Inputs: {"dialog_during": true, "none_dialog": true, "killed_on_answer": false, "after_hook_dialog": true, "exit1_dialog": true, "exit2_dialog": true, "timeout_dialog": true}

wrote 7 scrubbed fixtures to ../../docs/spikes/S1-fixtures
