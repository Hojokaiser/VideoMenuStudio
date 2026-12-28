#pragma once
/* The mouse pointer on the video window: a hand, an arrow, or whatever VLC shows itself. */
class hand_c
{
public:
    ~hand_c();
    enum pointer_t { VLC, ARROW, HAND };
    void Show( pointer_t );
private:
    struct sys_t;
    sys_t *p_sys = nullptr;
};
