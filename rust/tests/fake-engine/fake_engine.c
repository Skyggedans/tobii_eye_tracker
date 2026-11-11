/* A stand-in for the Tobii Stream Engine, for the loader and the real-backend
 * tests. It exports the 13 symbols tobii-hub calls, with the 4.25 signatures,
 * and behaves enough like a tracker for the adapter to be exercised without
 * hardware.
 *
 * Compiled three times by build.sh:
 *   - libfake_stream_engine.so        the normal 4.25 fake
 *   - libfake_stream_engine_old.so    -DFAKE_OLD_VERSION: reports 2.2.2.363 and
 *                                     aborts if anything creates an API, so a
 *                                     version gate that runs too late dies loudly
 *   - libfake_incomplete.so           -DFAKE_INCOMPLETE: only the version call
 *
 * The mode comes from FAKE_SE_MODE, read on every call:
 *   fail-device     tobii_device_create returns TOBII_ERROR_CONNECTION_FAILED
 *   fail-subscribe  tobii_gaze_point_subscribe returns 13
 *   fail-process    the second tobii_device_process_callbacks after a device
 *                   was created returns 5, so one round of samples arrives
 *                   before the connection appears to drop
 */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef int32_t tobii_error_t;
typedef struct {
    int32_t major;
    int32_t minor;
    int32_t revision;
    int32_t build;
} tobii_version_t;
typedef struct {
    int64_t timestamp_us;
    uint32_t validity;
    float position_xy[2];
} tobii_gaze_point_t;
typedef struct {
    int64_t timestamp_us;
    uint32_t position_validity;
    float position_xyz[3];
    uint32_t rotation_validity_xyz[3];
    float rotation_xyz[3];
} tobii_head_pose_t;
typedef uint32_t tobii_user_presence_status_t;

typedef void (*tobii_device_url_receiver_t)(const char* url, void* user_data);
typedef void (*tobii_gaze_point_callback_t)(tobii_gaze_point_t const* point, void* user_data);
typedef void (*tobii_head_pose_callback_t)(tobii_head_pose_t const* pose, void* user_data);
typedef void (*tobii_user_presence_callback_t)(tobii_user_presence_status_t status,
                                               int64_t timestamp_us, void* user_data);

tobii_error_t tobii_get_api_version(tobii_version_t* version) {
#ifdef FAKE_OLD_VERSION
    version->major = 2;
    version->minor = 2;
    version->revision = 2;
    version->build = 363;
#else
    version->major = 4;
    version->minor = 25;
    version->revision = 0;
    version->build = 3;
#endif
    return 0;
}

#ifndef FAKE_INCOMPLETE

struct tobii_api_t {
    int sentinel;
};

struct tobii_device_t {
    tobii_gaze_point_callback_t gaze;
    void* gaze_user;
    tobii_head_pose_callback_t head;
    void* head_user;
    tobii_user_presence_callback_t presence;
    void* presence_user;
};

static struct tobii_api_t api_state = { 1 };
static struct tobii_device_t device_state;

static unsigned api_creates;
static unsigned api_destroys;
static unsigned device_creates;
static unsigned device_process_calls;
static int64_t sample_seq;

static const char* fake_mode(void) {
    const char* value = getenv("FAKE_SE_MODE");
    return value != NULL ? value : "";
}

static int in_mode(const char* name) {
    return strcmp(fake_mode(), name) == 0;
}

const char* tobii_error_message(tobii_error_t error) {
    return error == 0 ? "no error" : "fake stream engine failure";
}

tobii_error_t tobii_api_create(struct tobii_api_t** api, const void* custom_alloc,
                               const void* custom_log) {
#ifdef FAKE_OLD_VERSION
    /* A version gate that runs after api_create must fail the test loudly. */
    (void)custom_alloc;
    (void)custom_log;
    api_creates++;
    *api = &api_state;
    abort();
#else
    (void)custom_alloc;
    (void)custom_log;
    api_creates++;
    *api = &api_state;
    return 0;
#endif
}

tobii_error_t tobii_api_destroy(struct tobii_api_t* api) {
    (void)api;
    api_destroys++;
    return 0;
}

tobii_error_t tobii_enumerate_local_device_urls(struct tobii_api_t* api,
                                                tobii_device_url_receiver_t receiver,
                                                void* user_data) {
    (void)api;
    if (receiver != NULL) {
        receiver("fake://0", user_data);
    }
    return 0;
}

tobii_error_t tobii_device_create(struct tobii_api_t* api, const char* url, int field_of_use,
                                  struct tobii_device_t** device) {
    (void)api;
    (void)url;
    (void)field_of_use;
    if (in_mode("fail-device")) {
        return 5;
    }
    device_creates++;
    device_process_calls = 0;
    memset(&device_state, 0, sizeof device_state);
    *device = &device_state;
    return 0;
}

tobii_error_t tobii_device_destroy(struct tobii_device_t* device) {
    (void)device;
    memset(&device_state, 0, sizeof device_state);
    return 0;
}

tobii_error_t tobii_gaze_point_subscribe(struct tobii_device_t* device,
                                         tobii_gaze_point_callback_t callback, void* user_data) {
    if (in_mode("fail-subscribe")) {
        return 13;
    }
    device->gaze = callback;
    device->gaze_user = user_data;
    return 0;
}

tobii_error_t tobii_gaze_point_unsubscribe(struct tobii_device_t* device) {
    device->gaze = NULL;
    device->gaze_user = NULL;
    return 0;
}

tobii_error_t tobii_head_pose_subscribe(struct tobii_device_t* device,
                                        tobii_head_pose_callback_t callback, void* user_data) {
    device->head = callback;
    device->head_user = user_data;
    return 0;
}

tobii_error_t tobii_head_pose_unsubscribe(struct tobii_device_t* device) {
    device->head = NULL;
    device->head_user = NULL;
    return 0;
}

tobii_error_t tobii_user_presence_subscribe(struct tobii_device_t* device,
                                            tobii_user_presence_callback_t callback,
                                            void* user_data) {
    device->presence = callback;
    device->presence_user = user_data;
    return 0;
}

tobii_error_t tobii_user_presence_unsubscribe(struct tobii_device_t* device) {
    device->presence = NULL;
    device->presence_user = NULL;
    return 0;
}

tobii_error_t tobii_device_process_callbacks(struct tobii_device_t* device) {
    int64_t base;

    device_process_calls++;
    if (in_mode("fail-process") && device_process_calls >= 2) {
        return 5;
    }

    base = (int64_t)device_creates * 1000000;
    if (device->gaze != NULL) {
        tobii_gaze_point_t point;
        point.timestamp_us = base + sample_seq++;
        point.validity = 1;
        point.position_xy[0] = 0.25f;
        point.position_xy[1] = 0.75f;
        device->gaze(&point, device->gaze_user);
    }
    if (device->head != NULL) {
        tobii_head_pose_t pose;
        unsigned axis;
        pose.timestamp_us = base + sample_seq++;
        pose.position_validity = 1;
        pose.position_xyz[0] = 1.0f;
        pose.position_xyz[1] = 2.0f;
        pose.position_xyz[2] = 3.0f;
        for (axis = 0; axis < 3; axis++) {
            pose.rotation_validity_xyz[axis] = 1;
        }
        pose.rotation_xyz[0] = 0.1f;
        pose.rotation_xyz[1] = 0.2f;
        pose.rotation_xyz[2] = 0.3f;
        device->head(&pose, device->head_user);
    }
    if (device->presence != NULL) {
        device->presence(2u, base + sample_seq++, device->presence_user);
    }
    return 0;
}

#endif /* FAKE_INCOMPLETE */
