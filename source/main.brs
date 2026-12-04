' Entry point for the IPTV Player application
sub RunUserInterface()
    screen = CreateObject("roSGScreen")
    m.port = CreateObject("roMessagePort")
    screen.setMessagePort(m.port)

    ' Health beat. The global node is shared with every component, and its fields must exist
    ' BEFORE CreateScene so that nothing can observe or write a field that is not there
    ' (rule 11). lastKeySec: the last key press seen by PlayerScreen or MainScene, in
    ' nowSec seconds (0 = none yet). playerState: the video state, "off" when no player.
    ' The main thread reads these fields straight off the node; it only reads, and an
    ' occasionally stale value is fine for a diagnostic line.
    gn = screen.getGlobalNode()
    gn.addFields({ lastKeySec: 0, playerState: "off" })

    startSec = CreateObject("roDateTime").AsSeconds()
    reportPreviousSession()
    ' Written at launch too, so a session that dies inside the first beat interval is not
    ' mistaken for the one before it.
    writeSession(buildSessionRecord(startSec, startSec, 0, "off", 0))

    scene = screen.CreateScene("MainScene")
    screen.show()

    while true
        msg = wait(300000, m.port)
        if msg = invalid
            nowSec = CreateObject("roDateTime").AsSeconds()
            videoState = gn.playerState
            keyAge = sessionKeyAge(gn.lastKeySec, startSec, nowSec)
            writeSession(buildSessionRecord(startSec, nowSec, keyAge, videoState, 0))
            print "[HEALTH] up="; Int((nowSec - startSec) / 60).ToStr(); " video="; videoState; " keyAge="; Int(keyAge / 60).ToStr()
        else if type(msg) = "roSGScreenEvent"
            if msg.isScreenClosed()
                nowSec = CreateObject("roDateTime").AsSeconds()
                videoState = gn.playerState
                keyAge = sessionKeyAge(gn.lastKeySec, startSec, nowSec)
                writeSession(buildSessionRecord(startSec, nowSec, keyAge, videoState, 1))
                return
            end if
        end if
    end while
end sub

' Seconds since the last key press, or since launch when there was none.
function sessionKeyAge(lastKey as dynamic, startSec as integer, nowSec as integer) as integer
    base = startSec
    if lastKey <> invalid and lastKey > 0 then base = lastKey
    age = nowSec - base
    if age < 0 then age = 0
    return age
end function

' The record is numbers and a video state word only: no channel name, URL or token is ever
' part of it.
function buildSessionRecord(startSec as integer, beatSec as integer, keyAge as integer, videoState as string, clean as integer) as string
    return "start=" + startSec.ToStr() + ";beat=" + beatSec.ToStr() + ";keyAge=" + keyAge.ToStr() + ";video=" + videoState + ";clean=" + clean.ToStr()
end function

' Its own registry section: RestoreStoreIfEmpty and DumpStore only ever touch `userdata`.
sub writeSession(record as string)
    sec = CreateObject("roRegistrySection", "diag")
    sec.Write("lastSession", record)
    sec.Flush()
end sub

function sessionField(record as string, key as string) as string
    for each part in record.Split(";")
        eq = Instr(1, part, "=")
        if eq > 1
            if Mid(part, 1, eq - 1) = key then return Mid(part, eq + 1)
        end if
    end for
    return ""
end function

' Reading it: clean=0 with video=playing, lasted near 240+ min and keyAge near 240 min is the
' Bandwidth saver's signature. It cannot tell Home from a crash; the console's
' scrpt.ctx.run.exit line does that, so read it before a relaunch.
sub reportPreviousSession()
    sec = CreateObject("roRegistrySection", "diag")
    if not sec.Exists("lastSession") then return
    record = sec.Read("lastSession")
    if record = "" then return
    startSec = sessionField(record, "start").ToInt()
    beatSec = sessionField(record, "beat").ToInt()
    keyAge = sessionField(record, "keyAge").ToInt()
    videoState = sessionField(record, "video")
    clean = sessionField(record, "clean")
    print "[HEALTH] previous session: lasted="; Int((beatSec - startSec) / 60).ToStr(); " keyAge="; Int(keyAge / 60).ToStr(); " video="; videoState; " clean="; clean
end sub
