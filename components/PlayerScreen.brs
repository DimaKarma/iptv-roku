' PlayerScreen

' The reconnect numbers, in ONE place. BrightScript has no constants, so this is a function
' returning an AA literal: init caches it in m.lim and every sub reads m.lim.NAME, and the
' contract tests read the same literal from this text. Change a number here and nowhere else.
'   STALL_NEW       first buffering of an explicit start (zap, Retry, Replay, selection)
'   STALL_REBUFFER  buffering after the channel had been playing
'   STALL_RESTART   first buffering of an automatic restart
'   BACKOFF         seconds to wait before automatic restart 1, 2, 3
'   BUDGET_PLAYED   automatic restarts for a channel that has played
'   BUDGET_NEW      automatic restarts for a channel that never played
'   STABLE_SEC      continuous playing that refills the budget
'   CAP_COUNT / CAP_WINDOW   hard cap: at most CAP_COUNT restarts in CAP_WINDOW seconds
'   NEVER           the deadline of a timer that is not armed (a disarm stores it)
function playerLimits() as object
    return {
        STALL_NEW: 15.0,
        STALL_REBUFFER: 10.0,
        STALL_RESTART: 10.0,
        BACKOFF: [1.0, 2.0, 3.0],
        BUDGET_PLAYED: 3,
        BUDGET_NEW: 1,
        STABLE_SEC: 60.0,
        CAP_COUNT: 8,
        CAP_WINDOW: 1800.0,
        NEVER: 1000000000.0
    }
end function

sub init()
    m.lim = playerLimits()
    m.video = m.top.findNode("video")
    m.spinner = m.top.findNode("spinner")
    m.spinnerAnim = m.top.findNode("playSpinnerAnim")
    m.loadingLabel = m.top.findNode("loadingLabel")
    
    m.overlayGroup = m.top.findNode("overlayGroup")
    m.overlayName = m.top.findNode("overlayName")
    m.overlayGroupLabel = m.top.findNode("overlayGroupLabel")
    m.overlayTime = m.top.findNode("overlayTime")
    m.overlayEpg = m.top.findNode("overlayEpg")
    
    m.miniBanner = m.top.findNode("miniBanner")
    m.miniBannerLabel = m.top.findNode("miniBannerLabel")
    
    m.errorDialog = m.top.findNode("errorDialog")
    m.errorMsg = m.top.findNode("errorMsg")
    m.errorOptions = m.top.findNode("errorOptions")
    
    m.toastBg = m.top.findNode("toastBg")
    m.toastLabel = m.top.findNode("toastLabel")
    
    m.overlayTimer = m.top.findNode("overlayTimer")
    m.miniBannerTimer = m.top.findNode("miniBannerTimer")
    m.toastTimer = m.top.findNode("toastTimer")
    m.clockTimer = m.top.findNode("clockTimer")
    m.okTimer = m.top.findNode("okTimer")
    m.stallTimer = m.top.findNode("stallTimer")
    m.recentTimer = m.top.findNode("recentTimer")
    m.reconnectTimer = m.top.findNode("reconnectTimer")
    m.stableTimer = m.top.findNode("stableTimer")
    
    m.zapLine2 = m.top.findNode("zapLine2")
    m.zapUntil = m.top.findNode("zapUntil")
    m.zapProgress = m.top.findNode("zapProgress")

    m.zapperPanel = m.top.findNode("zapperPanel")
    m.zapperGrid = m.top.findNode("zapperGrid")
    m.zapperTimer = m.top.findNode("zapperTimer")
    
    m.video.observeField("state", "onVideoStateChange")
    m.overlayTimer.observeField("fire", "hideOverlay")
    m.miniBannerTimer.observeField("fire", "hideMiniBanner")
    m.toastTimer.observeField("fire", "hideToast")
    m.clockTimer.observeField("fire", "updateClock")
    m.okTimer.observeField("fire", "onOkLongPress")
    m.stallTimer.observeField("fire", "onStallTimeout")
    m.recentTimer.observeField("fire", "onRecentTimer")
    m.reconnectTimer.observeField("fire", "onReconnectTimer")
    m.stableTimer.observeField("fire", "onStableTimer")
    
    m.zapperGrid.observeField("itemSelected", "onZapperSelected")
    m.zapperGrid.observeField("itemFocused", "onZapperFocused")
    m.zapperTimer.observeField("fire", "closeZapper")
    
    m.okLongFired = false
    ' True only between an OK PRESS that this screen saw and its release. The release is
    ' acted on only when armed: a press that went to another node (the error dialog's
    ' list, the zapper) must not turn its release into an action here.
    m.okArmed = false
    ' Stall watchdog and delayed Recent. hasPlayed: a `playing` was seen since the last
    ' playIndex. recentPending: the Recent timer is still to be armed by that `playing`.
    ' recentName: the channel the Recent timer was armed for (invalid = adult group).
    m.hasPlayed = false
    m.recentPending = false
    m.recentName = invalid
    ' False once the player was left. A late `error` or `finished` from the stopped video
    ' must not open the dialog and take focus from the screen that now has it.
    m.active = false
    
    ' Automatic reconnect (1.4.0). autoRetriesLeft: written by init, playIndex, the first
    ' `playing` after an explicit start, onStableTimer and the decrement in onIncident, and
    ' nowhere else (restartCurrent never writes it). playedSinceStart: a `playing` was seen
    ' since the last playIndex. incidentOpen: an incident is being handled. reconnectPending:
    ' a restart is scheduled and its timer is armed. reconnectCaption: the text shown while
    ' reconnecting. reconnectStamps: Uptime(0) of each automatic restart (the hard cap).
    ' The three deadlines are Uptime(0) values so that a Timer fire that was already queued
    ' when its timer was stopped can be recognised as stale and ignored.
    m.autoRetriesLeft = 0
    m.playedSinceStart = false
    m.incidentOpen = false
    m.reconnectPending = false
    m.reconnectCaption = ""
    m.reconnectStamps = []
    m.reconnectAttempt = 0
    m.awaitingOk = false
    m.rebufferStart = 0
    m.lastState = ""
    m.stallDeadline = m.lim.NEVER
    m.stableDeadline = m.lim.NEVER
    m.reconnectDeadline = m.lim.NEVER
    
    m.errorOptions.observeField("itemSelected", "onErrorOptionSelected")
    
    theme = getTheme()
    ' Cached here, not fetched per zap: getTheme() builds an 11-key AA on every call
    ' and showMiniBanner is on the channel-change hot path (GEMINI.md #17).
    m.theme = theme
    if theme <> invalid
        m.overlayName.color = theme.colorText
        ' The category is a fact, not an accent. It was rendering in focusBright,
        ' which made green mean four different things across the app.
        m.overlayGroupLabel.color = theme.colorTextDim
        m.overlayTime.color = theme.colorText
        m.miniBannerLabel.color = theme.colorText
        m.errorDialog.color = theme.colorSurface
        m.toastBg.color = theme.colorSurface
        m.toastLabel.color = theme.colorText
        m.errorOptions.color = theme.colorTextDim
        m.errorOptions.focusedColor = theme.colorOnAccent
    end if
    
    m.currentIndex = -1
    ' Previous channel (the Replay key). prevIndex indexes m.top.playlist, which is replaced
    ' on every start, so it is reset in onPlayCommand and exitPlayer. prevQualified: the
    ' current channel has played 10 s (set in onRecentTimer). cameByReplay: it was reached
    ' by Replay. replayJump: the playIndex call in progress comes from the Replay key.
    m.prevIndex = -1
    m.prevQualified = false
    m.cameByReplay = false
    m.replayJump = false
end sub

sub addErrorOption(parent as object, title as string)
    item = parent.createChild("ContentNode")
    item.title = title
end sub

sub onPlayCommand()
    ' A new playlist: nothing of the previous session's indices means anything now.
    m.prevIndex = -1
    m.prevQualified = false
    m.cameByReplay = false
    m.replayJump = false
    m.currentIndex = -1
    ' Before the empty-playlist return: a restart scheduled for the old playlist must not
    ' fire into this one.
    cancelReconnect()
    if m.top.playlist = invalid or m.top.playlist.Count() = 0 then return
    idx = m.top.startIndex
    if idx = invalid or idx < 0 or idx >= m.top.playlist.Count() then idx = 0
    playIndex(idx)
end sub

sub playIndex(idx as integer)
    ' FIRST statements, before any early return: a Replay flag must never outlive the call
    ' it was raised for.
    viaReplay = m.replayJump
    m.replayJump = false
    if m.top.playlist = invalid or m.top.playlist.Count() = 0 return
    if idx < 0 or idx >= m.top.playlist.Count() return
    
    ' Previous channel bookkeeping, BEFORE m.currentIndex changes. The outgoing channel
    ' becomes the previous one only if it is another channel than the one starting, it
    ' qualified (played 10 s, was reached by Replay, or this very jump is a Replay so that
    ' A and B toggle) and it is not an adult-group channel. The target becoming current
    ' clears prevIndex, so Replay never restarts the channel already playing.
    if m.currentIndex >= 0 and m.currentIndex < m.top.playlist.Count()
        if idx <> m.currentIndex
            if m.prevQualified or m.cameByReplay or viaReplay
                outgoing = m.top.playlist[m.currentIndex]
                if outgoing <> invalid
                    if not IsAdultGroup(outgoing.group) then m.prevIndex = m.currentIndex
                end if
            end if
        end if
    end if
    if m.prevIndex = idx then m.prevIndex = -1
    ' A Retry of the same channel keeps its status; any other start begins afresh.
    if idx <> m.currentIndex
        m.prevQualified = false
        m.cameByReplay = viaReplay
    end if

    m.currentIndex = idx
    m.active = true
    channel = m.top.playlist[idx]
    
    node = CreateObject("roSGNode", "ContentNode")
    node.title = channel.name
    node.url = channel.url
    node.streamFormat = "hls"
    
    m.video.content = node
    m.video.control = "play"
    
    ' Recent is no longer written here: a zap through ten channels used to push all ten.
    ' It is written by recentTimer, 10 s after the first `playing` of THIS channel. The
    ' adult-group exclusion is applied here, when the name is captured.
    disarmRecentTimer()
    m.hasPlayed = false
    m.recentPending = true
    if IsAdultGroup(channel.group)
        m.recentName = invalid
        ' The only delete site of the stored resume channel in the player: playing an
        ' adult-group channel at all removes it, and nothing derived from it is stored.
        ClearLastChannel()
    else
        m.recentName = channel.name
    end if
    ' An explicit start: a fresh budget, a fresh hard-cap window, nothing pending.
    cancelReconnect()
    disarmStableTimer()
    m.incidentOpen = false
    m.playedSinceStart = false
    m.autoRetriesLeft = m.lim.BUDGET_NEW
    m.reconnectCaption = ""
    m.reconnectStamps = []
    m.awaitingOk = false
    m.rebufferStart = 0
    armStallWatchdog(m.lim.STALL_NEW)
    
    m.errorDialog.visible = false
    
    ' Set the loading caption HERE, not only from onVideoStateChange. That observer
    ' fires on a state CHANGE, and a zap while the video is already "buffering" does
    ' not change the state -- so the caption kept naming the previous channel during a
    ' fast surf. Same class as the Settings action field that only fired once.
    m.loadingLabel.text = "Loading: " + channel.name

    ' The guide (m.global.epg, a large map copied on every read) is read ONCE per channel
    ' change; the banner and the overlay both take the looked-up programme info.
    info = EpgFind(m.global.epg, channel.name, m.global.nowSec)
    showMiniBanner(channel, info)
    updateOverlayData(channel, info)
    
    focusPlayer()
end sub

sub onVideoStateChange()
    state = m.video.state
    prev = m.lastState
    m.lastState = state
    ' Not after exitPlayer wrote "off": the `stopped` that follows it must not overwrite it.
    if m.active then m.global.playerState = state
    ' Only `playing` keeps the stable timer running.
    if state <> "playing" then disarmStableTimer()
    ' `stopped` and `paused` are NEVER incidents: a stop that the OS or this file asked for
    ' must not be undone by the reconnect logic, and a pause is the viewer's own act. They
    ' have no branch below on purpose.
    if state = "buffering"
        m.spinner.visible = true
        m.spinnerAnim.control = "start"
        m.loadingLabel.visible = true
        if m.reconnectCaption <> ""
            m.loadingLabel.text = m.reconnectCaption
        else if m.currentIndex >= 0 and m.top.playlist <> invalid
            m.loadingLabel.text = "Loading: " + m.top.playlist[m.currentIndex].name
        else
            m.loadingLabel.text = "Loading…"
        end if
        ' While a restart is pending or an incident is being handled the video is stopped
        ' on purpose; a buffering seen then must not arm a watchdog of its own.
        if m.reconnectPending or m.incidentOpen then return
        ' A buffering that follows playing is timed, to tune STALL_REBUFFER later.
        if m.hasPlayed and prev = "playing" then m.rebufferStart = Uptime(0)
        ' A buffering AFTER playing restarts the watchdog at the shorter rebuffer limit. The
        ' first buffering of a new channel keeps the one playIndex armed (STALL_NEW), and the
        ' first of an automatic restart the one restartCurrent armed (STALL_RESTART).
        if m.hasPlayed then armStallWatchdog(m.lim.STALL_REBUFFER)
    else if state = "playing"
        m.spinner.visible = false
        m.spinnerAnim.control = "stop"
        m.loadingLabel.visible = false
        m.reconnectCaption = ""
        disarmStallWatchdog()
        m.hasPlayed = true
        if m.rebufferStart > 0
            print "[PLAY] rebuffer ms="; Int((Uptime(0) - m.rebufferStart) * 1000).ToStr()
            m.rebufferStart = 0
        end if
        if m.awaitingOk
            m.awaitingOk = false
            print "[PLAY] reconnect ok attempt="; m.reconnectAttempt.ToStr()
        end if
        ' The first `playing` after an explicit start lifts the budget from the new-channel
        ' value to the played value, once.
        if not m.playedSinceStart
            m.playedSinceStart = true
            m.autoRetriesLeft = m.lim.BUDGET_PLAYED
        end if
        armStableTimer()
        if m.recentPending
            m.recentPending = false
            armRecentTimer()
        end if
    else if state = "error"
        onIncident("error")
    else if state = "finished"
        ' A `finished` from the OUTGOING stream can land after playIndex started the next
        ' one. Until the current stream has reached `playing` it is not ours to act on.
        if not m.hasPlayed then return
        ' A live stream that ends is a failure from the viewer's side.
        onIncident("finished")
    end if
end sub

' The one place a playback failure is handled: a hard error, a stream that ended after it
' had played, or a watchdog fire. It either schedules an automatic restart of the channel
' that is ALREADY on screen (never another one) or, when the budget or the hard cap is
' spent, opens the dialog exactly as before.
sub onIncident(kind as string)
    if not m.active then return
    if m.incidentOpen then return
    if m.reconnectPending then return
    m.incidentOpen = true
    disarmStallWatchdog()
    disarmStableTimer()
    m.rebufferStart = 0
    played = 0
    if m.hasPlayed then played = 1
    code = 0
    ec = m.video.errorCode
    if ec <> invalid then code = ec
    print "[PLAY] incident kind="; kind; " played="; played.ToStr(); " left="; m.autoRetriesLeft.ToStr(); " code="; code.ToStr()
    if m.autoRetriesLeft > 0 and restartsInWindow() < m.lim.CAP_COUNT
        total = m.lim.BUDGET_NEW
        if m.playedSinceStart then total = m.lim.BUDGET_PLAYED
        m.autoRetriesLeft = m.autoRetriesLeft - 1
        attempt = total - m.autoRetriesLeft
        if attempt < 1 then attempt = 1
        m.reconnectAttempt = attempt
        slot = attempt - 1
        if slot > m.lim.BACKOFF.Count() - 1 then slot = m.lim.BACKOFF.Count() - 1
        m.reconnectCaption = "Reconnecting... (" + attempt.ToStr() + "/" + total.ToStr() + ")"
        m.reconnectPending = true
        ' The failure tail used to disarm the Recent timer, and so must this branch: a
        ' stream that dies 7 to 10 s after its first playing must not be pushed to Recent
        ' or saved as the resume channel during the back-off. restartCurrent applies the
        ' same two lines again and is the authoritative one (it runs last, right before the
        ' next playing consults the flag); recentName is left alone (invalid for an adult
        ' channel).
        m.recentTimer.control = "stop"
        m.recentPending = not m.prevQualified
        ' The failure tail used to hide these; here the viewer must keep seeing them.
        m.spinner.visible = true
        m.spinnerAnim.control = "start"
        m.loadingLabel.text = m.reconnectCaption
        m.loadingLabel.visible = true
        armReconnectTimer(m.lim.BACKOFF[slot])
    else
        print "[PLAY] gave up"
        if kind = "finished"
            failPlayback("The stream ended.")
        else if kind = "stall"
            failPlayback("Stream is not responding.")
        else
            failPlayback("Couldn't play this stream.")
        end if
    end if
end sub

' Restarts in the last CAP_WINDOW seconds; also drops the stamps that aged out.
function restartsInWindow() as integer
    now = Uptime(0)
    kept = []
    for each st in m.reconnectStamps
        if now - st < m.lim.CAP_WINDOW then kept.Push(st)
    end for
    m.reconnectStamps = kept
    return kept.Count()
end function

' Back-off elapsed. A fire that was already queued when the timer was stopped (the viewer
' zapped away, or another incident re-armed it) fails one of the three checks and does
' nothing.
sub onReconnectTimer()
    if not m.active or not m.reconnectPending then return
    if m.reconnectDeadline >= m.lim.NEVER then return
    if Uptime(0) < m.reconnectDeadline - 0.25
        rearmUntil(m.reconnectTimer, m.reconnectDeadline)
        return
    end if
    restartCurrent()
end sub

' Restarts the channel that is ALREADY playing, and nothing else. It is deliberately not
' playIndex(m.currentIndex): playIndex rewrites the Replay bookkeeping, the resume channel
' and the budget, and an automatic restart must change none of them. It returns at once
' when the player is not active and it never makes the player active.
sub restartCurrent()
    if not m.active then return
    if m.top.playlist = invalid then return
    if m.currentIndex < 0 or m.currentIndex >= m.top.playlist.Count() then return
    channel = m.top.playlist[m.currentIndex]
    if channel = invalid then return

    node = CreateObject("roSGNode", "ContentNode")
    node.title = channel.name
    node.url = channel.url
    node.streamFormat = "hls"

    ' ALL the state first, the play command LAST: should the platform deliver a state
    ' change synchronously, the observer must already see an armed watchdog, a cleared
    ' incident and no pending restart, or the state would be swallowed.
    m.hasPlayed = false
    armStallWatchdog(m.lim.STALL_RESTART)
    m.incidentOpen = false
    m.reconnectPending = false
    m.awaitingOk = true
    m.reconnectStamps.Push(Uptime(0))
    ' Recent: a channel that already played 10 s was recorded; one that did not will be
    ' recorded by the next `playing`, under the name playIndex captured (invalid for an
    ' adult channel, so nothing is written for it).
    m.recentTimer.control = "stop"
    if m.prevQualified
        m.recentPending = false
    else
        m.recentPending = true
    end if
    m.video.content = node
    m.video.control = "play"
end sub

' Why the three timer handlers re-arm instead of just returning when a fire looks early:
' Uptime() is a single-precision Float of seconds since the TV booted. On a set that stays
' on for weeks the spacing of representable values grows to 0.25 s and then 0.5 s, so an
' ON-TIME fire can read as before its deadline, and a Timer that does not repeat would
' never fire again (a spinner for ever, every later incident ignored). So an early-looking
' fire restarts the SAME timer for the time that is left (never less than 0.3 s) and
' returns; a real fire therefore always lands, at most a fraction of a second late. A
' genuinely stale fire is still harmless: after a disarm the deadline is NEVER and the
' handler returns, and after a re-arm the restart just lands on the new deadline. The
' deadline itself is not touched here.
sub rearmUntil(timer as object, deadline as float)
    secs = deadline - Uptime(0)
    if secs < 0.3 then secs = 0.3
    timer.control = "stop"
    timer.duration = secs
    timer.control = "start"
end sub

' Cancels a scheduled restart. Called by what STARTS something (playIndex, exitPlayer) and
' by the dialog; never by opening the zapper, the OK overlay, long-OK or `*`.
sub cancelReconnect()
    m.reconnectTimer.control = "stop"
    m.reconnectPending = false
    m.reconnectDeadline = m.lim.NEVER
end sub

' Stop, set, start: assigning duration to a running timer is unreliable.
sub armReconnectTimer(seconds as float)
    m.reconnectTimer.control = "stop"
    m.reconnectTimer.duration = seconds
    m.reconnectDeadline = Uptime(0) + seconds
    m.reconnectTimer.control = "start"
end sub

sub armStableTimer()
    m.stableTimer.control = "stop"
    m.stableTimer.duration = m.lim.STABLE_SEC
    m.stableDeadline = Uptime(0) + m.lim.STABLE_SEC
    m.stableTimer.control = "start"
end sub

' A disarmed deadline is "never", not 0: a stale fire compares against it and 0 would pass.
sub disarmStableTimer()
    m.stableTimer.control = "stop"
    m.stableDeadline = m.lim.NEVER
end sub

' The channel has been playing STABLE_SEC without a break: the budget is full again.
sub onStableTimer()
    if not m.active then return
    if m.video.state <> "playing" then return
    if m.stableDeadline >= m.lim.NEVER then return
    if Uptime(0) < m.stableDeadline - 0.25
        rearmUntil(m.stableTimer, m.stableDeadline)
        return
    end if
    m.autoRetriesLeft = m.lim.BUDGET_PLAYED
    print "[PLAY] stable"
end sub

' Common tail of a spent budget: nothing may fire later for this channel, the spinner goes,
' the dialog opens. Called from onIncident's no-budget branch only.
sub failPlayback(reason as string)
    if not m.active then return
    disarmStallWatchdog()
    disarmRecentTimer()
    m.spinner.visible = false
    m.spinnerAnim.control = "stop"
    m.loadingLabel.visible = false
    showErrorDialog(reason)
end sub

' (Re)start the stall watchdog. Stop, set, start: assigning duration to a running timer
' is unreliable (see showMiniBanner). The deadline is what a queued stale fire is checked
' against.
sub armStallWatchdog(seconds as float)
    m.stallTimer.control = "stop"
    m.stallTimer.duration = seconds
    m.stallDeadline = Uptime(0) + seconds
    m.stallTimer.control = "start"
end sub

' A disarmed deadline is "never", not 0, so that a fire queued before the stop is ignored.
sub disarmStallWatchdog()
    m.stallTimer.control = "stop"
    m.stallDeadline = m.lim.NEVER
end sub

' The stream never reached `playing` in time (or stalled after it): stop it, then handle it
' as an incident. A stale fire (the watchdog was re-armed or disarmed meanwhile) does nothing.
sub onStallTimeout()
    if not m.active then return
    if m.stallDeadline >= m.lim.NEVER then return
    if Uptime(0) < m.stallDeadline - 0.25
        rearmUntil(m.stallTimer, m.stallDeadline)
        return
    end if
    m.video.control = "stop"
    onIncident("stall")
end sub

sub armRecentTimer()
    m.recentTimer.control = "stop"
    m.recentTimer.duration = 10.0
    m.recentTimer.control = "start"
end sub

' Also forgets the pending state, so a later `playing` of the SAME channel (after a
' stall, say) cannot arm a timer that playIndex or exitPlayer already cancelled.
sub disarmRecentTimer()
    m.recentTimer.control = "stop"
    m.recentPending = false
end sub

' Fires 10 s after playback started: the channel it was armed for goes into Recent.
sub onRecentTimer()
    ' The channel has played 10 s: it qualifies as "previous" when the next one starts.
    m.prevQualified = true
    if m.recentName <> invalid
        PushRecent(m.recentName)
        ' The only write site of the resume channel. The argument is m.recentName, the
        ' name captured when THIS timer was armed, never the playlist entry at the
        ' current index (a zap in the meantime must not store the channel zapped to).
        SaveLastChannel(m.recentName)
        m.recentName = invalid
    end if
end sub

' Labels and actions are written in ONE pass into two parallel lists, so the menu's length
' and its behaviour cannot drift apart. This menu is now variable-length, and the dispatch
' below reads m.errorActions rather than a fixed index -- with hardcoded indices, dropping
' one row would silently move "Back" from 3 to 2, so Back would do nothing and index 2
' would toggle favourites on a channel that has none.
function buildErrorOptions() as object
    c = CreateObject("roSGNode", "ContentNode")
    m.errorActions = []

    addErrorOption(c, "Retry")
    m.errorActions.Push("retry")

    addErrorOption(c, "Next channel")
    m.errorActions.Push("next")

    ' Offered ONLY when the channel already is a favourite. This dialog is open because the
    ' stream would not play, so inviting the user to bookmark it made no sense. The REMOVE
    ' case is the reason the option exists at all (TASK-18 Part B): a dead favourite cannot
    ' be removed from the grid, because this dialog holds the focus.
    isFav = false
    if m.currentIndex >= 0 and m.top.playlist <> invalid
        ch = m.top.playlist[m.currentIndex]
        if ch <> invalid then isFav = IsFavorite(ch.name)
    end if
    if isFav
        addErrorOption(c, "Remove from favorites")
        m.errorActions.Push("fav")
    end if

    addErrorOption(c, "Back")
    m.errorActions.Push("back")

    return c
end function

sub showErrorDialog(reason as string)
    m.okTimer.control = "stop"
    m.okArmed = false
    ' The dialog is about to take focus, so nothing else may be holding it or running.
    disarmStallWatchdog()
    disarmStableTimer()
    cancelReconnect()
    ' The zapper panel can be open (select a dead channel in it, wait, and its 5 s timer
    ' used to take the focus back from this list). closeZapper() BEFORE the dialog takes
    ' focus, never after: it ends in focusPlayer(), which would steal it.
    closeZapper()
    msg = reason
    code = m.video.errorCode
    if code <> invalid
        if code <> 0 then msg = msg + " (code " + code.ToStr() + ")"
    end if
    m.errorMsg.text = msg
    m.errorOptions.content = buildErrorOptions()
    m.errorDialog.visible = true
    m.errorOptions.setFocus(true)
end sub

sub onErrorOptionSelected()
    idx = m.errorOptions.itemSelected
    ' Bound-check rather than trust. itemSelected is a plain integer and can outlive the
    ' menu it indexed: the favourite row removes itself, so the content is rebuilt one row
    ' shorter while the cursor still holds the old position.
    if m.errorActions = invalid or idx < 0 or idx >= m.errorActions.Count() then return
    action = m.errorActions[idx]

    if action = "retry"
        if m.currentIndex >= 0 then playIndex(m.currentIndex)
    else if action = "next"
        zapDown()
    else if action = "fav"
        if m.currentIndex >= 0 and m.top.playlist <> invalid
            ch = m.top.playlist[m.currentIndex]
            if ch <> invalid
                ' The row is only built for a channel that IS a favourite, and nothing can
                ' change that while this dialog holds focus -- onKeyEvent's errorDialog
                ' branch passes only back/OK/up/down, so the "*" toggle cannot reach the
                ' player here. So this is always a removal today. The toast still reports
                ' what ToggleFavorite actually DID rather than what that reasoning predicts,
                ' because the reasoning is about the current key handling and the toast
                ' should not start lying if that changes.
                isFav = ToggleFavorite(ch.name)
                if isFav
                    showToast("Added to favorites")
                else
                    showToast("Removed from favorites")
                end if
                ' Rebuild, because the row just removed itself. Replacing `content` resets
                ' the list to its first item on its own, so no jumpToItem is needed --
                ' and note this LabelList PINS the focused row at the top of the panel and
                ' scrolls the items under it, so "which row is highlighted" cannot be read
                ' from a screenshot by y-coordinate. Press an arrow and compare two
                ' captures instead.
                m.errorOptions.content = buildErrorOptions()
                m.errorOptions.setFocus(true)
            end if
        end if
    else if action = "back"
        exitPlayer()
    end if
end sub

sub showOverlay()
    ' The two panels overlap. Without this the banner draws on top of the overlay
    ' whenever OK is pressed within the banner's few seconds.
    hideMiniBanner()
    m.overlayGroup.visible = true
    updateClock()
    m.clockTimer.control = "start"
    m.overlayTimer.control = "start"
end sub

sub hideOverlay()
    m.overlayGroup.visible = false
    m.clockTimer.control = "stop"
end sub

sub updateOverlayData(channel as object, info as object)
    m.overlayName.text = channel.name
    if channel.group <> invalid
        m.overlayGroupLabel.text = channel.group
    else
        m.overlayGroupLabel.text = ""
    end if
    
    s = ""
    if info.now <> invalid then s = "Now: " + info.now.t + " (" + EpgFmtHM(info.now.s) + "-" + EpgFmtHM(info.now.e) + ")"
    if info.next <> invalid then s = s + "   Next: " + info.next.t
    m.overlayEpg.text = s
end sub

' Row 1 is always the channel. Row 2 is the programme when the guide has one, and
' the channel's category when it does not -- roughly two thirds of channels have no
' guide at all, and the whole Sport2 category has none, so a "no programme
' information" string would be the most-shown text in the app and would repeat for
' hundreds of consecutive zaps. The category is always true, always non-empty
' (M3uParser falls back to "Uncategorized") and tells the viewer where they are.
' Which of the two it is reads from the colour, from the presence of the end time,
' and from the progress foot -- three signals, no layout change either way.
sub showMiniBanner(channel as object, info as object)
    if channel = invalid then return

    m.miniBannerLabel.text = channel.name

    dur = 3.0
    if info.now <> invalid
        m.zapLine2.text = info.now.t
        m.zapLine2.color = m.theme.colorText
        m.zapUntil.text = "until " + EpgFmtHM(info.now.e)
        setZapProgress(info.now)
        dur = 4.5          ' more to read; every zap restarts the timer, so a burst
                           ' only ever runs the LAST banner to completion
    else
        grp = ""
        if channel.group <> invalid then grp = channel.group
        m.zapLine2.text = grp
        m.zapLine2.color = m.theme.colorTextDim
        m.zapUntil.text = ""
        m.zapProgress.visible = false
    end if

    m.miniBanner.visible = true
    ' Assigning duration to a RUNNING timer is unreliable: stop, set, start.
    m.miniBannerTimer.control = "stop"
    m.miniBannerTimer.duration = dur
    m.miniBannerTimer.control = "start"
end sub

' Computed once, at show time. The banner lives 3-4.5s, over which the bar would
' move about 0.05% of its width -- observing nowSec to animate it would be pure cost
' on the zap hot path.
sub setZapProgress(prog as object)
    span = prog.e - prog.s
    if span <= 0
        m.zapProgress.visible = false
        return
    end if
    nowSec = m.global.nowSec
    if nowSec = invalid or nowSec <= 0 then nowSec = CreateObject("roDateTime").AsSeconds()
    frac = (nowSec - prog.s) / span
    if frac < 0 then frac = 0
    if frac > 1 then frac = 1
    w = Int(1040 * frac)
    if w < 8 then w = 8   ' a just-started programme must not read as "no data"
    m.zapProgress.width = w
    m.zapProgress.visible = true
end sub

sub hideMiniBanner()
    m.miniBannerTimer.control = "stop"
    m.miniBanner.visible = false
end sub

sub showToast(msg as string)
    m.toastLabel.text = msg
    m.toastBg.visible = true
    m.toastTimer.control = "start"
end sub

sub hideToast()
    m.toastBg.visible = false
end sub

sub onOkLongPress()
    m.okLongFired = true
    ' The player must not act while it is not the active screen. The error dialog's "Back" row
    ' calls exitPlayer() on the OK press, and that same press can still reach onKeyEvent and arm
    ' this timer; its release goes to ChannelsScreen, so the timer fires on a dead player and
    ' would silently favourite the dead channel.
    if m.active <> true or m.errorDialog.visible or m.zapperPanel.visible then return
    if m.currentIndex < 0 or m.top.playlist = invalid then return
    ch = m.top.playlist[m.currentIndex]
    if ch = invalid then return
    isFav = ToggleFavorite(ch.name)
    if isFav
        showToast("Added to favorites")
    else
        showToast("Removed from favorites")
    end if
end sub

sub updateClock()
    dt = CreateObject("roDateTime")
    dt.ToLocalTime()
    h = dt.GetHours().ToStr()
    m_str = dt.GetMinutes().ToStr()
    if h.Len() = 1 then h = "0" + h
    if m_str.Len() = 1 then m_str = "0" + m_str
    m.overlayTime.text = h + ":" + m_str
end sub

sub zapUp()
    zap(-1)
end sub

sub zapDown()
    zap(1)
end sub

' Can the arrows land on this entry? It must be playable, and (OWNER'S RULE) flipping with
' the arrows never goes from a non-adult channel onto an adult-group one: such entries are
' passed over exactly like incompatible ones. When the channel being left is itself adult
' (chosen explicitly in the grid, search or zapper panel) nothing is skipped, otherwise the
' arrows would be dead inside the adult category. The zapper PANEL does not use this: picking
' an adult channel there is an explicit choice.
function zapTargetOk(ch as dynamic, fromAdult as boolean) as boolean
    if ch = invalid then return false
    if ch.compatible <> true then return false
    if not fromAdult
        if IsAdultGroup(ch.group) then return false
    end if
    return true
end function

' One search for both directions (zapUp and zapDown only pick the step). It visits every
' OTHER entry once and never the current channel again, so when nothing qualifies nothing
' happens: no restart of the channel already playing and no dialog.
sub zap(stepDelta as integer)
    if m.top.playlist = invalid or m.top.playlist.Count() = 0 return
    
    count = m.top.playlist.Count()
    idx = m.currentIndex
    
    fromAdult = false
    tries = count
    if idx >= 0 and idx < count
        tries = count - 1
        cur = m.top.playlist[idx]
        if cur <> invalid then fromAdult = IsAdultGroup(cur.group)
    end if
    
    for i = 1 to tries
        idx = idx + stepDelta
        if idx < 0
            idx = count - 1
        else if idx >= count
            idx = 0
        end if
        
        if zapTargetOk(m.top.playlist[idx], fromAdult)
            playIndex(idx)
            return
        end if
    end for
end sub

' The Replay key: back to the channel that played before this one. The target is
' re-checked NOW, not trusted from when it was stored: in range, compatible and not an
' adult-group channel (an adult channel is reachable only by an explicit choice).
sub playPrevious()
    if m.active <> true then return
    pl = m.top.playlist
    ok = false
    if pl <> invalid and m.prevIndex >= 0 and m.prevIndex < pl.Count()
        target = pl[m.prevIndex]
        if target <> invalid
            if target.compatible = true and not IsAdultGroup(target.group) then ok = true
        end if
    end if
    if not ok
        showToast("No previous channel")
        return
    end if
    m.replayJump = true
    playIndex(m.prevIndex)
end sub

sub exitPlayer()
    m.okTimer.control = "stop"
    m.okArmed = false
    disarmStallWatchdog()
    disarmStableTimer()
    cancelReconnect()
    disarmRecentTimer()
    m.hasPlayed = false
    m.prevIndex = -1
    m.prevQualified = false
    m.cameByReplay = false
    m.replayJump = false
    m.active = false
    m.global.playerState = "off"
    m.video.control = "stop"
    m.errorDialog.visible = false
    m.top.exitRequested = not m.top.exitRequested
end sub

sub openZapper()
    m.okTimer.control = "stop"
    m.okArmed = false
    if m.top.playlist = invalid or m.top.playlist.Count() = 0 then return
    ' Time the rebuild. This runs on the render thread, so it must be the GLOBAL Uptime()
    ' and never CreateObject("roTimespan") -- that is a MAIN|TASK-only component and rule
    ' 20 makes it a hard failure here. The number settles a standing open item: the panel
    ' recreates every node on every open, and nobody has ever measured whether that costs
    ' anything on 1548 channels or is lost in the noise.
    t0 = Uptime(0)
    ' hide overlay/banner
    hideOverlay()
    hideMiniBanner()
    ' build content from the current category
    root = CreateObject("roSGNode", "ContentNode")
    
    favSet = {}
    favs = LoadFavorites()
    if favs <> invalid
        for each f in favs
            favSet[f] = true
        end for
    end if
    
    for each ch in m.top.playlist
        item = root.createChild("ChannelContent")
        item.name = ch.name
        item.favorite = (favSet[ch.name] <> invalid)
        item.compatible = (ch.compatible = true)
    end for
    m.zapperGrid.content = root
    if m.currentIndex >= 0 then m.zapperGrid.jumpToItem = m.currentIndex
    m.zapperPanel.visible = true
    m.zapperGrid.setFocus(true)         ' focus the GRID, not the panel (rule #9)
    m.zapperTimer.control = "start"
    ' Index, never the group title: the console on 8085 is unauthenticated, and one of
    ' this playlist's categories is one the owner would not want printed.
    print "[ZAPPER] open items="; m.top.playlist.Count(); " ms="; Int((Uptime(0) - t0) * 1000)
end sub

sub focusPlayer()
    if m.errorOptions <> invalid then m.errorOptions.setFocus(false)
    if m.zapperGrid <> invalid then m.zapperGrid.setFocus(false)
    m.top.setFocus(true)
end sub

sub closeZapper()
    m.zapperTimer.control = "stop"
    m.zapperPanel.visible = false
    focusPlayer()
end sub

sub onZapperFocused()
    ' activity — restart auto-hide
    if m.zapperPanel.visible
        m.zapperTimer.control = "stop"
        m.zapperTimer.control = "start"
    end if
end sub

sub onZapperSelected()
    if not m.zapperPanel.visible then return   ' panel hidden — ignore
    idx = m.zapperGrid.itemSelected
    if idx = invalid or m.top.playlist = invalid then return
    if idx < 0 or idx >= m.top.playlist.Count() then return
    ch = m.top.playlist[idx]
    if ch = invalid then return
    if ch.compatible <> true
        showToast("Stream not supported")
        return                          ' keep the panel open, don't change channel
    end if
    closeZapper()
    playIndex(idx)                      ' playIndex focuses the player and updates everything
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if press then m.global.lastKeySec = m.global.nowSec
    handled = false
    if m.zapperPanel.visible
        if press
            m.zapperTimer.control = "stop"
            m.zapperTimer.control = "start"
            if key = "back"
                closeZapper()
                handled = true
            else if key = "up" or key = "down" or key = "OK"
                handled = false                 ' navigation and select go to the grid
            else if key = "left" or key = "right" or key = "options"
                handled = true                  ' swallow
            end if
        else
            if key = "back" or key = "left" or key = "right" or key = "options"
                handled = true
            end if
        end if
    else if m.errorDialog.visible
        if press
            if key = "back"
                exitPlayer()
                handled = true
            else if key = "OK" or key = "up" or key = "down"
                ' Let errorOptions handle it
                handled = false
            end if
        end if
    else
        if key = "OK"
            if press
                ' Never arm the long-press timer once exitPlayer() has run (m.active = false).
                if m.active <> true then return true
                m.okLongFired = false
                m.okArmed = true
                m.okTimer.control = "start"
                handled = true
            else
                m.okTimer.control = "stop"
                if m.okArmed and m.okLongFired = false
                    if m.overlayGroup.visible
                        hideOverlay()
                    else
                        showOverlay()
                    end if
                end if
                m.okArmed = false
                handled = true
            end if
        else if press
            if key = "back"
                exitPlayer()
                handled = true
            else if key = "up"
                zapUp()
                handled = true
            else if key = "down"
                zapDown()
                handled = true
            else if key = "left"
                openZapper()
                handled = true
            else if key = "replay"
                playPrevious()
                handled = true
            else if key = "options"
                if m.currentIndex >= 0 and m.top.playlist <> invalid
                    ch = m.top.playlist[m.currentIndex]
                    isFav = ToggleFavorite(ch.name)
                    if isFav
                        showToast("Added to favorites")
                    else
                        showToast("Removed from favorites")
                    end if
                end if
                handled = true
            end if
        end if
    end if
    return handled
end function
