return {
    options = {
        tracks = { type = "boolean", title = "Show track changes", default = true },
        seconds = { type = "number", title = "Seconds to show", default = 5, min = 1, max = 30, step = 1 },
        width = { type = "number", title = "Width", default = 420, min = 280, max = 600, step = 10 },
    },
}
