return {
    options = {
        showReset = { type = "boolean", title = "Show reset time in the bar", default = true },
        warningPercent = { type = "number", title = "Warning at (%)", default = 70, min = 1, max = 100, step = 1 },
        criticalPercent = { type = "number", title = "Critical at (%)", default = 90, min = 1, max = 100, step = 1 },
    },
}
