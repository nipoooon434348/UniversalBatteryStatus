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
// One deliberate detail mirrors comptest exactly: a FRESH companion_proxy
// client is started for every value read (and the registry-listing client
// is freed before any value read). Reusing one client across the registry
// listing and the value reads silently failed on a real iPhone — the
// registry listed fine, but every value lookup then returned no data.
// (That was the "helper exited 1: no battery reading for watch" failure
// seen on 2026-12-11: the helper ran, found the Watch, but could not
// read any value through the reused client.)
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

// Read one registry key for a watch, on a FRESH companion_proxy client
// (see the note at the top — reusing a client fails). On success returns
// 1 and sets *out to the response plist (caller frees it). On failure
// returns 0 and sets *err_out to the companion_proxy error code, or -1
// if the client itself could not be started.
static int read_registry_key(idevice_t device, const char *watch_udid,
                             const char *key, plist_t *out, int *err_out)
{
    companion_proxy_client_t cpx = NULL;
    companion_proxy_error_t err =
        companion_proxy_client_start_service(device, &cpx, NULL);
    if (err != COMPANION_PROXY_E_SUCCESS || !cpx) {
        *err_out = (err != COMPANION_PROXY_E_SUCCESS) ? (int)err : -1;
        return 0;
    }
    plist_t val = NULL;
    err = companion_proxy_get_value_from_registry(cpx, watch_udid, key, &val);
    companion_proxy_client_free(cpx);
    if (err != COMPANION_PROXY_E_SUCCESS) {
        if (val) plist_free(val);
        *err_out = (int)err;
        return 0;
    }
    *out = val;
    return 1;
}

// Extract an unsigned integer for `key` from a get_value response plist.
// Returns 1 on success (sets *out), 0 if the key is absent or not a uint.
static int response_uint(plist_t val, const char *key, uint64_t *out)
{
    if (!val) return 0;
    plist_t node = plist_dict_get_item(val, key);
    if (!node || plist_get_node_type(node) != PLIST_UINT) return 0;
    // libplist 2.x: plist_get_uint_val returns void, not a status code —
    // the type check above is the validation.
    plist_get_uint_val(node, out);
    return 1;
}

// Extract a boolean-or-uint for `key` (BatteryIsCharging is a boolean in
// the registry; accept either shape). Returns 1 on success.
static int response_bool(plist_t val, const char *key, int *out)
{
    if (!val) return 0;
    plist_t node = plist_dict_get_item(val, key);
    if (!node) return 0;
    if (plist_get_node_type(node) == PLIST_BOOLEAN) {
        *out = plist_bool_val_is_true(node) ? 1 : 0;
        return 1;
    }
    if (plist_get_node_type(node) == PLIST_UINT) {
        uint64_t u = 0;
        plist_get_uint_val(node, &u);
        *out = (u != 0) ? 1 : 0;
        return 1;
    }
    return 0;
}

// Extract a string for `key` from a get_value response plist.
// Returns a freshly allocated string on success, NULL otherwise.
static char *response_string(plist_t val, const char *key)
{
    if (!val) return NULL;
    plist_t node = plist_dict_get_item(val, key);
    if (!node || plist_get_node_type(node) != PLIST_STRING) return NULL;
    char *result = NULL;
    plist_get_string_val(node, &result);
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

    // List paired watches, then free that client (see the note at the
    // top — value reads use fresh clients).
    companion_proxy_client_t cpx = NULL;
    if (companion_proxy_client_start_service(device, &cpx, NULL)
            != COMPANION_PROXY_E_SUCCESS || !cpx) {
        fprintf(stderr, "watchbattery: could not start companion_proxy\n");
        idevice_free(device);
        return 1;
    }
    plist_t registry = NULL;
    companion_proxy_error_t cerr =
        companion_proxy_get_device_registry(cpx, &registry);
    companion_proxy_client_free(cpx);
    if (cerr != COMPANION_PROXY_E_SUCCESS || !registry) {
        fprintf(stderr, "watchbattery: could not list paired watches\n");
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
        idevice_free(device);
        return 1;
    }

    // BatteryCurrentCapacity is the must-have; ProductType and
    // BatteryIsCharging are best-effort. Each read is on its own client.
    uint64_t capacity = 0;
    int have_capacity = 0;
    {
        plist_t val = NULL;
        int err = 0;
        if (read_registry_key(device, watch_udid,
                              "BatteryCurrentCapacity", &val, &err)) {
            have_capacity = response_uint(val, "BatteryCurrentCapacity",
                                          &capacity);
            plist_free(val);
            if (!have_capacity) {
                fprintf(stderr, "watchbattery: BatteryCurrentCapacity not in registry\n");
                free(watch_udid);
                idevice_free(device);
                return 1;
            }
        } else {
            fprintf(stderr, "watchbattery: BatteryCurrentCapacity lookup failed (error %d)\n", err);
            free(watch_udid);
            idevice_free(device);
            return 1;
        }
    }
    if (capacity > 100) {
        fprintf(stderr, "watchbattery: BatteryCurrentCapacity out of range (%llu)\n",
                (unsigned long long)capacity);
        free(watch_udid);
        idevice_free(device);
        return 1;
    }

    char *product_type = NULL;
    {
        plist_t val = NULL;
        int err = 0;
        if (read_registry_key(device, watch_udid,
                              "ProductType", &val, &err)) {
            product_type = response_string(val, "ProductType");
            plist_free(val);
        }
        // ProductType is cosmetic; a failed read does not fail the run.
    }

    int charging = 0, have_charging = 0;
    {
        plist_t val = NULL;
        int err = 0;
        if (read_registry_key(device, watch_udid,
                              "BatteryIsCharging", &val, &err)) {
            have_charging = response_bool(val, "BatteryIsCharging",
                                          &charging);
            plist_free(val);
        }
        // Charging state is cosmetic; a failed read does not fail the run.
    }

    free(watch_udid);
    idevice_free(device);

    if (product_type) {
        printf("ProductType: %s\n", product_type);
        free(product_type);
    }
    printf("BatteryCurrentCapacity: %llu\n", (unsigned long long)capacity);
    if (have_charging) {
        printf("BatteryIsCharging: %d\n", charging);
    }
    return 0;
}
