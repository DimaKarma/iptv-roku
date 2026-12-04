' Main scene logic for handling UI and initializing tasks
sub init()
    m.background = m.top.findNode("background")
    m.spinner = m.top.findNode("spinner")
    m.spinnerAnim = m.top.findNode("loadSpinnerAnim")
    m.statusLabel = m.top.findNode("statusLabel")
    m.errorLabel = m.top.findNode("errorLabel")
    m.errorHintLabel = m.top.findNode("errorHintLabel")
    m.brandGroup = m.top.findNode("brandGroup")
    
    m.channelsScreen = m.top.findNode("channelsScreen")
    m.playerScreen = m.top.findNode("playerScreen")
    m.searchScreen = m.top.findNode("searchScreen")
    m.settingsScreen = m.top.findNode("settingsScreen")
    
    m.onboardingGroup = m.top.findNode("onboardingGroup")
    m.onboardingKeyboard = m.top.findNode("onboardingKeyboard")
    m.onboardingOk = m.top.findNode("onboardingOk")
    
    ' Which screen asked for playback, so Back from the player can return there.
    m.playOrigin = "channels"
    m.channelsScreen.observeField("playRequest", "onPlayRequest")
    m.channelsScreen.observeField("openSearch", "onOpenSearch")
    m.channelsScreen.observeField("openSettings", "onOpenSettings")
    
    m.playerScreen.observeField("exitRequested", "onPlayerExit")
    
    m.searchScreen.observeField("exitRequested", "onChildScreenExit")
    m.searchScreen.observeField("playRequest", "onSearchPlayRequest")
    
    m.settingsScreen.observeField("exitRequested", "onChildScreenExit")
    ' Observe the TRIGGER, not the payload: repeating the same action leaves the
    ' string unchanged and a field observer only fires on change. Exactly one
    ' observer here -- watching both fields would handle every action twice.
    m.settingsScreen.observeField("actionCommand", "onSettingsAction")

    ' EPG state. epgFailed drives the About text; epgNoticeShown limits the toast to
    ' once per session (epgRefreshTimer retries hourly, forever); epgUserInitiated
    ' forces a toast for the one load the user explicitly asked for.
    m.epgFailed = false
    m.epgNoticeShown = false
    m.epgUserInitiated = false
    m.epgGeneratedText = ""

    m.onboardingOk.observeField("buttonSelected", "onOnboardingSave")
    CenterKeyboard(m.onboardingKeyboard, 300)
    
    m.epgRefreshTimer = m.top.findNode("epgRefreshTimer")
    m.epgRefreshTimer.observeField("fire", "onEpgRefresh")
    
    m.top.findNode("nowTimer").observeField("fire", "onNowTick")
    m.top.findNode("nowTimer").control = "start"
    
    theme = getTheme()
    if theme <> invalid
        m.background.color = theme.colorBg
        m.statusLabel.color = theme.colorTextDim
        m.errorLabel.color = theme.colorText
        m.errorHintLabel.color = theme.colorTextDim
    end if
    
    m.top.setFocus(true)
    
    m.playlistResultCache = invalid
    ' True for the playlist load started at launch (and an error-screen retry of that
    ' same failed load); false for every load started from Settings. Only a launch load
    ' may start the resume playback.
    m.launchLoad = false
    
    if m.global.epg = invalid then m.global.addField("epg", "assocarray", false)
    if m.global.epgReady = invalid then m.global.addField("epgReady", "boolean", false)
    if m.global.theme = invalid then m.global.addField("theme", "assocarray", false)
    m.global.theme = getTheme()
    if m.global.nowSec = invalid then m.global.addField("nowSec", "integer", false)
    m.global.nowSec = CreateObject("roDateTime").AsSeconds()

    runConfigTask()
end sub

sub runConfigTask()
    m.configTask = CreateObject("roSGNode", "ConfigTask")
    m.configTask.observeField("config", "onConfigLoaded")
    m.configTask.observeField("error", "onConfigError")
    m.configTask.control = "RUN"
end sub

sub onConfigLoaded()
    config = m.configTask.config
    m.configCache = config
    
    url = ""
    sec = CreateObject("roRegistrySection", "settings")
    if sec.Exists("playlistUrl")
        url = sec.Read("playlistUrl")
    end if
    
    if url = "" and config <> invalid and config.playlistUrl <> invalid and config.playlistUrl <> ""
        url = config.playlistUrl
    end if
    
    if url <> ""
        m.launchLoad = true
        startPlaylistLoad(url, false, false)
    else
        showOnboarding()
    end if
end sub

' clearCache=true makes the task delete playlist.json, playlist_meta.json and epg.json as
' its first step (the EPG is then fetched again by onPlaylistStatus, as after any load).
sub startPlaylistLoad(url as string, forceReload as boolean, clearCache as boolean)
    showLoading("Loading playlist…")
    m.currentUrl = url
    m.playlistTask = CreateObject("roSGNode", "PlaylistTask")
    m.playlistTask.playlistUrl = url
    m.playlistTask.forceReload = forceReload
    m.playlistTask.clearCache = clearCache
    m.playlistTask.observeField("status", "onPlaylistStatus")
    if m.configCache <> invalid and m.configCache.extraPlaylists <> invalid
        m.playlistTask.extraPlaylists = m.configCache.extraPlaylists
    end if
    m.playlistTask.control = "RUN"
end sub

sub onPlaylistStatus()
    status = m.playlistTask.status
    
    if status = "ok" or status = "cache"
        res = m.playlistTask.result
        if res <> invalid
            m.playlistResultCache = res
            showChannels(res)
            if m.launchLoad
                m.launchLoad = false
                m.channelsScreen.resumeCommand = not m.channelsScreen.resumeCommand
            end if
            
            epgUrl = ""
            sec = CreateObject("roRegistrySection", "settings")
            if sec.Exists("epgUrl")
                epgUrl = sec.Read("epgUrl")
            else if m.configCache <> invalid and m.configCache.epgUrl <> invalid
                epgUrl = m.configCache.epgUrl
            end if
            
            if epgUrl <> ""
                startEpgLoad(epgUrl)
            end if
        end if
    else if status = "error"
        err = m.playlistTask.error
        if err = invalid then err = "Unknown error"
        showError(err)
    end if
end sub

sub onConfigError()
    showError("config.json not found")
end sub

sub hideAllScreens()
    m.spinner.visible = false
    m.spinnerAnim.control = "stop"
    m.statusLabel.visible = false
    m.errorLabel.visible = false
    m.errorHintLabel.visible = false
    m.brandGroup.visible = false
    
    m.channelsScreen.visible = false
    m.playerScreen.visible = false
    m.searchScreen.visible = false
    m.settingsScreen.visible = false
    m.onboardingGroup.visible = false
end sub

sub showLoading(text as string)
    hideAllScreens()
    m.brandGroup.visible = true
    m.spinner.visible = true
    m.spinnerAnim.control = "start"
    m.statusLabel.visible = true
    m.statusLabel.text = text
end sub

sub showError(errText as string)
    hideAllScreens()
    m.brandGroup.visible = true
    m.errorLabel.visible = true
    m.errorLabel.text = errText
    m.errorHintLabel.visible = true
end sub

sub showOnboarding()
    hideAllScreens()
    m.onboardingGroup.visible = true
    CenterKeyboard(m.onboardingKeyboard, 300)
    m.onboardingKeyboard.setFocus(true)
end sub

sub onOnboardingSave()
    url = m.onboardingKeyboard.text
    if url <> ""
        sec = CreateObject("roRegistrySection", "settings")
        sec.Write("playlistUrl", url)
        sec.Flush()
        m.launchLoad = true
        startPlaylistLoad(url, false, false)
    end if
end sub

sub showChannels(res as object)
    hideAllScreens()
    m.channelsScreen.visible = true
    m.channelsScreen.playlistResult = res
    m.channelsScreen.setFocus(true)
end sub

sub onPlayRequest(event as object)
    m.playOrigin = "channels"
    startPlayback(event.getData())
end sub

sub onSearchPlayRequest(event as object)
    m.playOrigin = "search"
    startPlayback(event.getData())
end sub

sub startPlayback(req as dynamic)
    if req <> invalid and req.channels <> invalid
        hideAllScreens()
        m.playerScreen.visible = true
        
        m.playerScreen.playlist = req.channels
        m.playerScreen.startIndex = req.index
        m.playerScreen.playCommand = not m.playerScreen.playCommand
        
        m.playerScreen.setFocus(true)
    end if
end sub

sub onPlayerExit()
    hideAllScreens()
    if m.playOrigin = "search"
        ' Back to the results the viewer started from: same query, same list. The screen
        ' is only made visible again, never reset; restoreFocus puts focus on the card
        ' that was played.
        m.searchScreen.visible = true
        m.searchScreen.restoreFocus = not m.searchScreen.restoreFocus
    else
        m.channelsScreen.visible = true
        m.channelsScreen.restoreFocus = not m.channelsScreen.restoreFocus
    end if
end sub

sub onOpenSearch()
    if m.playlistResultCache <> invalid
        m.searchScreen.channels = m.playlistResultCache.channels
    end if
    hideAllScreens()
    m.searchScreen.visible = true
end sub

sub onOpenSettings()
    info = {
        playlistUrl: m.currentUrl,
        channelCount: 0,
        fetchedAt: "",
        source: "",
        epgUrl: ""
    }
    if m.playlistResultCache <> invalid
        if m.playlistResultCache.channels <> invalid
            info.channelCount = m.playlistResultCache.channels.Count()
        end if
        info.fetchedAt = fmtEpochLocal(m.playlistResultCache.fetchedAt)
        info.source = m.playlistResultCache.source
    end if
    if m.currentEpgUrl <> invalid then info.epgUrl = m.currentEpgUrl
    if m.epgCount <> invalid then info.epgCount = m.epgCount
    info.epgFailed = m.epgFailed
    info.epgGeneratedText = m.epgGeneratedText

    m.settingsScreen.info = info
    hideAllScreens()
    m.settingsScreen.visible = true
end sub

sub onChildScreenExit()
    hideAllScreens()
    m.channelsScreen.visible = true
    m.channelsScreen.restoreFocus = not m.channelsScreen.restoreFocus
end sub

sub onSettingsAction()
    action = m.settingsScreen.action
    ' Whatever Settings asks for, it is never a launch load: no resume playback after it.
    m.launchLoad = false
    if action = "refresh"
        startPlaylistLoad(m.currentUrl, true, false)
    else if action = "clearCache"
        ' Clear cache implies a forced reload.
        startPlaylistLoad(m.currentUrl, true, true)
    else if action = "urlChanged"
        startPlaylistLoad(m.settingsScreen.newUrl, false, false)
    else if action = "epgChanged"
        ' The user just asked for this load, so report its outcome even if a toast
        ' has already been shown this session.
        m.epgUserInitiated = true
        startEpgLoad(m.settingsScreen.newUrl)
    end if
end sub

sub startEpgLoad(url as string)
    m.currentEpgUrl = url
    m.epgTask = CreateObject("roSGNode", "EpgTask")
    m.epgTask.epgUrl = url
    m.epgTask.observeField("status", "onEpgStatus")
    m.epgTask.control = "RUN"
    
    m.epgRefreshTimer.control = "start"
end sub

sub onEpgStatus()
    status = m.epgTask.status
    if status = "ok" or status = "cache"
        res = m.epgTask.result
        if res <> invalid
            if m.global.epg = invalid then m.global.addField("epg", "assocarray", false)
            if m.global.epgReady = invalid then m.global.addField("epgReady", "boolean", false)
            m.global.epg = res.epg
            m.global.epgReady = not m.global.epgReady

            m.epgCount = res.count
            m.epgGenerated = res.generated
            ' Format once here, not in SettingsScreen.updateInfo -- that runs on every
            ' rail focus move, and roDateTime per focus event is the allocation
            ' pattern GEMINI.md #17 exists to prevent.
            m.epgGeneratedText = fmtEpochLocal(res.generated)
            m.epgFailed = false
        end if
    else if status = "error"
        ' EPG is an enhancement, not a requirement: channels must keep playing. So no
        ' showError() here -- that hides the grid. A log line, a durable record in
        ' About, and at most one toast.
        reason = m.epgTask.error
        if reason = invalid or reason = "" then reason = "unknown"
        print "MainScene: EPG unavailable (" + reason + ")"

        m.epgFailed = true
        m.epgCount = invalid

        if m.epgUserInitiated or not m.epgNoticeShown
            showNotice("Guide unavailable")
            m.epgNoticeShown = true
        end if
    end if
    ' Consumed either way: it marks one specific load, not a standing mode.
    m.epgUserInitiated = false
end sub

' Best-effort toast on whichever screen is in front. MainScene owns no toast of its
' own (each screen has a private one), so it routes via notice + noticeCommand.
' PlayerScreen is deliberately excluded: never interrupt playback for a guide message.
sub showNotice(msg as string)
    target = invalid
    if m.settingsScreen.visible
        target = m.settingsScreen
    else if m.channelsScreen.visible
        target = m.channelsScreen
    end if
    if target = invalid then return
    target.notice = msg
    target.noticeCommand = not target.noticeCommand
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if press then m.global.lastKeySec = m.global.nowSec
    handled = false
    if press
        if m.onboardingGroup.visible
            if key = "down"
                if m.onboardingKeyboard.hasFocus()
                    m.onboardingOk.setFocus(true)
                    handled = true
                end if
            else if key = "up"
                if m.onboardingOk.hasFocus()
                    m.onboardingKeyboard.setFocus(true)
                    handled = true
                end if
            end if
        else if key = "back"
            handled = false
        else if key = "OK"
            if m.errorLabel.visible
                if m.currentUrl <> invalid and m.currentUrl <> ""
                    startPlaylistLoad(m.currentUrl, false, false)
                    handled = true
                else
                    runConfigTask()
                    handled = true
                end if
            end if
        end if
    end if
    return handled
end function

' epoch (int/float/string) -> "YYYY-MM-DD HH:MM" in local time; otherwise ""
function fmtEpochLocal(v as dynamic) as string
    if v = invalid then return ""
    if GetInterface(v, "ifString") <> invalid then return v
    sec = 0
    if GetInterface(v, "ifInt") <> invalid
        sec = v
    else if GetInterface(v, "ifFloat") <> invalid or GetInterface(v, "ifDouble") <> invalid
        sec = Int(v)
    else
        return ""
    end if
    dt = CreateObject("roDateTime")
    dt.FromSeconds(sec)
    dt.ToLocalTime()
    y = dt.GetYear().ToStr()
    mo = dt.GetMonth().ToStr()
    if mo.Len() = 1 then mo = "0" + mo
    d = dt.GetDayOfMonth().ToStr()
    if d.Len() = 1 then d = "0" + d
    h = dt.GetHours().ToStr()
    if h.Len() = 1 then h = "0" + h
    mn = dt.GetMinutes().ToStr()
    if mn.Len() = 1 then mn = "0" + mn
    return y + "-" + mo + "-" + d + " " + h + ":" + mn
end function

sub onEpgRefresh()
    if m.currentEpgUrl <> invalid and m.currentEpgUrl <> ""
        startEpgLoad(m.currentEpgUrl)
    end if
end sub

sub onNowTick()
    m.global.nowSec = CreateObject("roDateTime").AsSeconds()
end sub
