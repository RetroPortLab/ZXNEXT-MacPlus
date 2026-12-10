#ifndef RTC_H
#define RTC_H
#include <stdint.h>
// the Next's clock as seconds since 1970 (its local time, as the Mac keeps it); 0 = none
int rtc_read(uint32_t *unix_local);
#endif
