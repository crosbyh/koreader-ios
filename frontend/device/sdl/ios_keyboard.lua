--[[--
Keeps dialogs clear of the iOS system keyboard.

The keyboard is drawn by iOS on top of our canvas, and KOReader's own keyboard
tracking (VirtualKeyboard) knows nothing about it. While text input is active,
poll how much of the canvas it covers, and have the topmost InputDialog lay
itself out again when that changes.
]]

local ffi = require("ffi")
local logger = require("logger")

ffi.cdef[[
int ko_ios_get_keyboard_overlap_pixels(void);
]]

local POLL_INTERVAL = 0.15 -- seconds

local IOSKeyboard = {
    height = 0, -- settled height, in canvas pixels
    _last = 0, -- last polled height
    _active = false, -- text input requested
    _polling = false,
    _frozen = false, -- a dialog is being rebuilt: leave the keyboard as it is
}

function IOSKeyboard:_relayout()
    local UIManager = require("ui/uimanager")
    -- Only the topmost widget: rebuilding a dialog replaces its input field, which
    -- a dialog above it (e.g. InputText's clipboard dialog) may be about to use.
    local dialog = UIManager:getTopmostVisibleWidget()
    if not dialog or not dialog.onKeyboardHeightChanged or not dialog._input_widget
            or dialog._input_widget.do_select
            or (dialog.system_keyboard_height or 0) == self.height then
        return
    end
    self._frozen = true
    local ok, err = pcall(dialog.onKeyboardHeightChanged, dialog)
    self._frozen = false
    if not ok then
        logger.err("IOSKeyboard: could not lay out dialog again:", err)
        dialog.system_keyboard_height = self.height -- don't retry forever
    end
end

function IOSKeyboard:_poll()
    local height = ffi.C.ko_ios_get_keyboard_overlap_pixels()
    -- Act on a height seen twice in a row, to skip the hide & show that iOS
    -- reports when focus moves from one field to another.
    local settled = height == self._last
    self._last = height
    if settled then
        self.height = height
        self:_relayout()
    end
    if self._active or height > 0 or not settled then
        self:_schedule()
    else
        self._polling = false
    end
end

function IOSKeyboard:_schedule()
    self._polling = true
    require("ui/uimanager"):scheduleIn(POLL_INTERVAL, self._poll, self)
end

--- Wraps the device's text input methods.
function IOSKeyboard:install(device)
    local start, stop = device.startTextInput, device.stopTextInput
    device.startTextInput = function()
        if self._frozen then return end
        start()
        self._active = true
        if not self._polling then self:_schedule() end
    end
    device.stopTextInput = function()
        if self._frozen then return end
        stop()
        self._active = false
    end
    device.getSystemKeyboardHeight = function()
        return self.height
    end
end

return IOSKeyboard
