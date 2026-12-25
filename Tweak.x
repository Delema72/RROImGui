#import <UIKit/UIKit.h>
#import <substrate.h>
#import "ios_overlay.h"
#include "cheats.h"
#include <pthread.h>

static void* boot_thread(void* arg) {
    (void)arg;
    sleep(20);
    for (int i = 0; i < 30; i++) {
        if (rro::init()) break;
        sleep(1);
    }
    ImGuiOverlay_Show();
    return NULL;
}

%ctor {
    pthread_t th; pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    pthread_create(&th, &at, boot_thread, NULL);
    pthread_attr_destroy(&at);
}
