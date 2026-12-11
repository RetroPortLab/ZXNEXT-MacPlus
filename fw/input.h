#ifndef INPUT_H
#define INPUT_H

#include <stdint.h>

enum { MK_UP = 0x100, MK_DOWN, MK_LEFT, MK_RIGHT, MK_ENTER, MK_ESC, MK_BACK };

#define MISC_RGB15K      0x02   // 15 kHz RGB on the VGA connector (HDMI 480p)
#define MISC_DVI         0x04
#define MISC_REBOOT_NEXT 0x80

void input_init(void);
void input_poll(void);
void input_release_all(void);
int  input_menu_key(void);
void input_menu_push(int k);
int  input_take_menu_toggle(void);
int  input_take_reset(void);
void input_joymouse(int on, int div);   // a joystick moves the mouse; div: the core's mouse speed (counts per pixel)
int  input_mouse_seen(void);            // a PS/2 mouse is plugged in

#endif
