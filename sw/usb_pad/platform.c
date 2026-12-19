/* Standard Xilinx Hello World platform helpers, reduced to what lw_usb_main.c uses. */
#include "xparameters.h"
#include "xil_cache.h"
#include "platform.h"

void init_platform(void)
{
#if defined(XPAR_MICROBLAZE_USE_ICACHE) && XPAR_MICROBLAZE_USE_ICACHE
    Xil_ICacheEnable();
#endif
#if defined(XPAR_MICROBLAZE_USE_DCACHE) && XPAR_MICROBLAZE_USE_DCACHE
    Xil_DCacheEnable();
#endif
}

void cleanup_platform(void)
{
#if defined(XPAR_MICROBLAZE_USE_DCACHE) && XPAR_MICROBLAZE_USE_DCACHE
    Xil_DCacheDisable();
#endif
#if defined(XPAR_MICROBLAZE_USE_ICACHE) && XPAR_MICROBLAZE_USE_ICACHE
    Xil_ICacheDisable();
#endif
}
