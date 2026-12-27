#pragma once

#include "json.h"
#include "device_types.h"
#include "image.h"
#include "keys.h"
#include "pointing.h"

typedef struct {
    os_mode_t os;
    const char *layout;
    const char *const *layouts;
    int layout_count;
    bool agent_connected;
    bool sd_present;
    const char *msc_image;
    bool msc_is_disc;
    const char *firmware;
    const char *board;
    const char *board_problem;
} control_status_t;

#define NETWORK_NAME_SIZE 33
#define NETWORK_ADDRESS_SIZE 16
#define NETWORK_SAVED 4
#define NETWORK_FOUND 20

typedef struct {
    bool enabled;
    const char *state;
    char ssid[NETWORK_NAME_SIZE];
    bool has_signal;
    int signal;
    const char *problem;
    char uplink[NETWORK_ADDRESS_SIZE];
    char address[NETWORK_ADDRESS_SIZE];
    int prefix;
    bool dhcp;
    char dns[NETWORK_ADDRESS_SIZE];
    char saved[NETWORK_SAVED][NETWORK_NAME_SIZE];
    int saved_count;
} control_network_t;

typedef struct {
    bool has_enabled;
    bool enabled;
    const char *address;
    bool has_prefix;
    int prefix;
    bool has_dhcp;
    bool dhcp;
    const char *dns;
} control_network_change_t;

typedef struct {
    char ssid[NETWORK_NAME_SIZE];
    int signal;
    bool secured;
    bool saved;
} control_wifi_t;

#define CONTROL_IMAGES 8

typedef struct {
    char name[IMAGE_NAME_SIZE];
    uint64_t size;
    bool starts_as_disk;
} control_image_t;

typedef struct {
    void (*get_status)(control_status_t *status);
    void (*set_mode)(os_mode_t os);
    const char *(*set_layout)(const char *name);
    letter_usage_t letter_usage;
    const char *(*fire_payload)(json_t *json, int steps);
    const char *(*type_text)(const char *text);
    const char *(*press_keys)(const key_chord_t *chord);
    const char *(*move_mouse)(const mouse_input_t *input);
    const char *(*move_pointer)(const pointer_input_t *input);
    const char *(*set_msc_image)(const char *name, image_as_t as);
    const char *(*list_images)(uint32_t from, control_image_t *found, int capacity, int *count, bool *more);
    void (*get_network)(control_network_t *network);
    const char *(*set_network)(const control_network_change_t *change);
    const char *(*scan_wifi)(control_wifi_t *found, int capacity, int *count);
    const char *(*join_wifi)(const char *ssid, const char *password);
    const char *(*forget_wifi)(const char *ssid);
} control_operations_t;

typedef struct {
    control_operations_t operations;
    json_t json;
} control_t;

void control_write_network(json_writer_t *writer, const control_network_t *network);
size_t control_network_event(const control_network_t *network, char *event, size_t capacity);
size_t control_handle(control_t *control, char *request, size_t length, char *reply, size_t capacity);
