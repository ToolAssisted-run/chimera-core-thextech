/* xtech-input.cpp - the engine's input method for the core (xtech-input.h).
 *
 * A pad is a player's ten controls, one bool each, which the host sets
 * before every step. The first pad is connected to the first player as soon
 * as the engine looks for a controller; the second is connected the first
 * time a button of it is down, as a second gamepad is.
 *
 * What the keyboard does besides - hotkeys, the menu's own keys, text
 * entry, the mouse - is not in the machine: the menus answer the players'
 * own controls.
 */
#include <new>
#include <string>

#include "globals.h"
#include "xtech-driver.h"
#include "xtech-input.h"

namespace Controls
{

static bool pad_any_down(int pad)
{
    for(int b = 0; b < XT_BTN_PER_PLAYER; b++)
        if(xtechdrv_pad_button(pad, b))
            return true;
    return false;
}

bool InputMethod_Chimera::Update(int player, Controls_t &c, CursorControls_t &m, EditorControls_t &e, HotkeysPressed_t &h)
{
    UNUSED(player);
    UNUSED(m);
    UNUSED(e);
    UNUSED(h);

    c.Up = xtechdrv_pad_button(pad, XT_BTN_UP);
    c.Down = xtechdrv_pad_button(pad, XT_BTN_DOWN);
    c.Left = xtechdrv_pad_button(pad, XT_BTN_LEFT);
    c.Right = xtechdrv_pad_button(pad, XT_BTN_RIGHT);
    c.Jump = xtechdrv_pad_button(pad, XT_BTN_JUMP);
    c.AltJump = xtechdrv_pad_button(pad, XT_BTN_ALTJUMP);
    c.Run = xtechdrv_pad_button(pad, XT_BTN_RUN);
    c.AltRun = xtechdrv_pad_button(pad, XT_BTN_ALTRUN);
    c.Drop = xtechdrv_pad_button(pad, XT_BTN_DROP);
    c.Start = xtechdrv_pad_button(pad, XT_BTN_START);
    return true;
}

void InputMethod_Chimera::Rumble(int ms, float strength)
{
    UNUSED(ms);
    UNUSED(strength);
}

InputMethodProfile_Chimera::InputMethodProfile_Chimera()
{
    this->Name = "Pad";
}

bool InputMethodProfile_Chimera::PollPrimaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return true;
}

bool InputMethodProfile_Chimera::PollSecondaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return true;
}

bool InputMethodProfile_Chimera::DeletePrimaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return true;
}

bool InputMethodProfile_Chimera::DeleteSecondaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return true;
}

const char *InputMethodProfile_Chimera::NamePrimaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return "(PAD)";
}

const char *InputMethodProfile_Chimera::NameSecondaryButton(ControlsClass c, size_t i)
{
    UNUSED(c);
    UNUSED(i);
    return "";
}

void InputMethodProfile_Chimera::SaveConfig(IniProcessing *ctl)
{
    UNUSED(ctl);
}

void InputMethodProfile_Chimera::LoadConfig(IniProcessing *ctl)
{
    UNUSED(ctl);
}

InputMethodProfile *InputMethodType_Chimera::AllocateProfile() noexcept
{
    return (InputMethodProfile *)new(std::nothrow) InputMethodProfile_Chimera;
}

InputMethodType_Chimera::InputMethodType_Chimera()
{
    this->Name = "Pad";
}

bool InputMethodType_Chimera::TestProfileType(InputMethodProfile *profile)
{
    return (bool)dynamic_cast<InputMethodProfile_Chimera *>(profile);
}

bool InputMethodType_Chimera::RumbleSupported()
{
    return false;
}

/* called once a frame the engine reads the controls: the step read them
 * (the lag frames are the steps that did not) */
void InputMethodType_Chimera::UpdateControlsPre()
{
    xtechdrv_controls_read();
}

void InputMethodType_Chimera::UpdateControlsPost()
{}

InputMethod *InputMethodType_Chimera::Poll(const std::vector<InputMethod *> &active_methods) noexcept
{
    for(int pad = 0; pad < XT_PLAYERS; pad++)
    {
        bool used = false;

        for(InputMethod *method : active_methods)
        {
            InputMethod_Chimera *m = dynamic_cast<InputMethod_Chimera *>(method);

            if(m && m->pad == pad)
                used = true;
        }

        if(used)
            continue;

        // the first pad is the first player's as soon as one is wanted
        if(pad != 0 && !pad_any_down(pad))
            return nullptr;

        InputMethod_Chimera *method = new(std::nothrow) InputMethod_Chimera;

        if(!method)
            return nullptr;

        method->pad = pad;
        method->Name = "Pad " + std::to_string(pad + 1);
        method->Type = this;
        return (InputMethod *)method;
    }

    return nullptr;
}

} // namespace Controls
