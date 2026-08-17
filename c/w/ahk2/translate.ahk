#Requires AutoHotkey v2.0

#!c:: {
    RunWait(
        'pwsh.exe -WindowStyle Hidden -Command "tre-clip"',
        ,
        "Hide"
    )
}

#!t:: {
    oldClipboard := ClipboardAll()

    A_Clipboard := ""
    Send "^c"

    if !ClipWait(1) {
        A_Clipboard := oldClipboard
        return
    }

    RunWait(
        'pwsh.exe -WindowStyle Hidden -Command "tre-clip"',
        ,
        "Hide"
    )

    Send "^v"

    Sleep 100
    A_Clipboard := oldClipboard
}