/* xtech-input.h - the engine's input method for the core: two pads whose
 * buttons the host sets before every step (xtech-driver.cpp), with nothing
 * of the computer's keyboard, mouse or gamepads in it. Included by the
 * engine's control/controls_methods.h and control/controls.cpp
 * (patches/0001) in place of the SDL keyboard, joystick and touch screen. */
#pragma once
#ifndef CHIMERA_PAD_H
#define CHIMERA_PAD_H

#include "controls.h"

namespace Controls
{

class InputMethod_Chimera : public InputMethod
{
public:
    int pad = 0;

    bool Update(int player, Controls_t &c, CursorControls_t &m, EditorControls_t &e, HotkeysPressed_t &h) override;
    void Rumble(int ms, float strength) override;
};

class InputMethodProfile_Chimera : public InputMethodProfile
{
public:
    InputMethodProfile_Chimera();

    bool PollPrimaryButton(ControlsClass c, size_t i) override;
    bool PollSecondaryButton(ControlsClass c, size_t i) override;
    bool DeletePrimaryButton(ControlsClass c, size_t i) override;
    bool DeleteSecondaryButton(ControlsClass c, size_t i) override;
    const char *NamePrimaryButton(ControlsClass c, size_t i) override;
    const char *NameSecondaryButton(ControlsClass c, size_t i) override;
    void SaveConfig(IniProcessing *ctl) override;
    void LoadConfig(IniProcessing *ctl) override;
};

class InputMethodType_Chimera : public InputMethodType
{
    InputMethodProfile *AllocateProfile() noexcept override;

public:
    InputMethodType_Chimera();

    bool TestProfileType(InputMethodProfile *profile) override;
    bool RumbleSupported() override;
    void UpdateControlsPre() override;
    void UpdateControlsPost() override;
    InputMethod *Poll(const std::vector<InputMethod *> &active_methods) noexcept override;
};

} // namespace Controls

#endif // #ifndef CHIMERA_PAD_H
