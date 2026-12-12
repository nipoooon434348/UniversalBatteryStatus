// CleanBattery — Helpers/watchbattery.c
//
// Small helper that reads the battery of the Apple Watch paired with a
// given iPhone, through that iPhone, using libimobiledevice's public
// companion_proxy API:
//
//   companion_proxy_client_start_service()   — open the companion proxy
//                                              service on the iPhone
//   companion_proxy_get_device_registry()    — list paired Watch UDIDs
//   companion_proxy_get_value_from_registry()— read BatteryCurrentCapacity,
//                                              BatteryIsCharging, ProductType
//                                              for one Watch UDID
//
// Attribution: this follows the mechanism of the "comptest" test utility
// by nikias (a libimobiledevice author), published as a public gist
// (https://gist.github.com/nikias/ebc6e975dc908f3741af0f789c5b1088).
// This file is our own code written from that public API usage — no
// binary from that gist or anywhere else is used. It is compiled from
// this source on every build (see the "Build watchbattery helper" shell
// script phase in CleanBattery.xcodeproj) and linked against the
// Homebrew libimobiledevice installed on the build machine. No prebuilt
// binary, no network, no telemetry.
//
// Usage: watchbattery <iphone-udid>
// Prints, on stdout, plain lines for the first paired watch found:
//   ProductType: Watch7,4
//   BatteryCurrentCapacity: 87
//   BatteryIsCharging: 1
// Exit 0 on success (BatteryCurrentCapacity obtained). Any failure
// prints nothing to stdout (diagnostics go to stderr) and exits
// non-zero. Serial numbers are never requested and never printed.
// The iPhone must be reachable over USB or Wi-Fi sync; an iPhone found
// only over Bluetooth cannot relay Watch battery.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <libimobiledevice/libimobiledevice.h>
#include <libimobiledevice/companion_proxy.h>
#include <plist/plist.h>

// Read one unsigned integer value for `key` from the watch registry.
// Returns 1 on success (and sets *out), 0 otherwise.
static int get_registry_uint(companion_proxy_client_t cpx,
                             const char *watch_udid, const char *key,
                             uint64_t *out)
{
    plist_t val = NULL;
    if (companion_proxy_get_value_from_registry(cpx, watch_udid, key, &val)
            != COMPANION_PROXY_E_SUCCESS) {
        return 0;
    }
    int ok = 0;
    if (val) {
        plist_t node = plist_dict_get_item(val, key);
        if (node && plist_get_node_type(node) == PLIST_UINT) {
            // libplist 2.x: plist_get_uint_val returns void, not a
            // status code — the type check above is the validation.
            plist_get_uint_val(node, out);
            ok = 1;
        }
        plist_free(val);
    }
    return ok;
}

// Read one string value for `key` from the watch registry.
// Returns a freshly allocated string on success, NULL otherwise.
static char *get_registry_string(companion_proxy_client_t cpx,
                                 const char *watch_udid, const char *key)
{
    plist_t val = NULL;
    if (companion_proxy_get_value_from_registry(cpx, watch_udid, key, &val)
            != COMPANION_PROXY_E_SUCCESS) {
        return NULL;
    }
    char *result = NULL;
    if (val) {
        plist_t node = plist_dict_get_item(val, key);
        if (node && plist_get_node_type(node) == PLIST_STRING) {
            plist_get_string_val(node, &result);
        }
        plist_free(val);
    }
    return result;
}

int main(int argc, char **argv)
{
    if (argc < 2 || !argv[1] || argv[1][0] == '\0') {
        fprintf(stderr, "usage: watchbattery <iphone-udid>\n");
        return 2;
    }
    const char *udid = argv[1];

    signal(SIGPIPE, SIG_IGN);
    alarm(30); // bound total runtime; the caller also enforces a timeout

    // The phone may still be appearing on usbmuxd; retry briefly.
    idevice_t device = NULL;
    for (int i = 0; i < 10 && !device; i++) {
        if (idevice_new_with_options(&device, udid,
                IDEVICE_LOOKUP_USBMUX | IDEVICE_LOOKUP_NETWORK)
                != IDEVICE_E_SUCCESS) {
            device = NULL;
            sleep(1);
        }
    }
    if (!device) {
        fprintf(stderr, "watchbattery: could not find device\n");
        return 1;
    }

    companion_proxy_client_t cpx = NULL;
    if (companion_proxy_client_start_service(device, &cpx, "watchbattery")
            != COMPANION_PROXY_E_SUCCESS || !cpx) {
        fprintf(stderr, "watchbattery: could not start companion_proxy\n");
        idevice_free(device);
        return 1;
    }

    plist_t registry = NULL;
    if (companion_proxy_get_device_registry(cpx, &registry)
            != COMPANION_PROXY_E_SUCCESS || !registry) {
        fprintf(stderr, "watchbattery: could not list paired watches\n");
        companion_proxy_client_free(cpx);
        idevice_free(device);
        return 1;
    }

    // First paired watch only.
    char *watch_udid = NULL;
    if (plist_array_get_size(registry) > 0) {
        plist_t item = plist_array_get_item(registry, 0);
        if (item) {
            plist_get_string_val(item, &watch_udid);
        }
    }
    plist_free(registry);
    if (!watch_udid) {
        fprintf(stderr, "watchbattery: no paired watch\n");
        companion_proxy_client_free(cpx);
        idevice_free(device);
        return 1;
    }

    // Collect everything first; print only on complete success, so a
    // partial read never yields a battery line without a value.
    char *product_type = get_registry_string(cpx, watch_udid, "ProductType");
    uint64_t capacity = 0, charging = 0;
    int have_capacity = get_registry_uint(cpx, watch_udid,
                                          "BatteryCurrentCapacity", &capacity);
    int have_charging = get_registry_uint(cpx, watch_udid,
                                          "BatteryIsCharging", &charging);
    free(watch_udid);
    companion_proxy_client_free(cpx);
    idevice_free(device);

    if (!have_capacity || capacity > 100) {
        fprintf(stderr, "watchbattery: no battery reading for watch\n");
        free(product_type);
        return 1;
    }

    if (product_type) {
        printf("ProductType: %s\n", product_type);
        free(product_type);
    }
    printf("BatteryCurrentCapacity: %llu\n", (unsigned long long)capacity);
    if (have_charging) {
        printf("BatteryIsCharging: %llu\n", (unsigned long long)charging);
    }
    return 0;
}
