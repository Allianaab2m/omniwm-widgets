return {
    options = {
        leadMinutes = { type = "number", title = "Show in the bar before (min)", default = 60, min = 5, max = 1440, step = 5 },
        noticeMinutes = { type = "number", title = "Notify before (min)", default = 5, min = 1, max = 60, step = 1 },
    },
}
