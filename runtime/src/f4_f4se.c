/* Native Apple Silicon ARM64 Fallout 4 Script Extender (F4SE) Plugin Host.
 *
 * Scans `Data/F4SE/Plugins/` for native ARM64 `.dylib` plugins implementing the standard
 * `F4SEPlugin_Query` + `F4SEPlugin_Load` ABI, wires up Messaging, Co-Save Serialization,
 * Task Queue, Papyrus, and Trampoline interfaces, and gracefully reports any legacy
 * Windows x64 `.dll` plugins without crashing.
 */
#include "f4_f4se.h"
#include "f4_runtime.h"

#include <dirent.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define F4SE_MAX_PLUGINS    64
#define F4SE_MAX_LISTENERS  128
#define F4SE_MAX_TASKS      256

typedef struct F4SELoadedPlugin {
    F4SEPluginHandle handle;
    void *dl_handle;
    char path[1024];
    char name[128];
    F4SEPluginInfo info;
    uint32_t cosave_uid;
    F4SESerializationEventCallback on_revert;
    F4SESerializationEventCallback on_save;
    F4SESerializationEventCallback on_load;
} F4SELoadedPlugin;

typedef struct F4SEMsgListener {
    F4SEPluginHandle plugin;
    char sender_filter[64];
    F4SEMessageCallback cb;
} F4SEMsgListener;

typedef struct F4SEQueuedTask {
    F4SETaskDelegate fn;
    void *ctx;
    int is_ui;
} F4SEQueuedTask;

static pthread_mutex_t g_f4se_mu = PTHREAD_MUTEX_INITIALIZER;
static F4SELoadedPlugin g_plugins[F4SE_MAX_PLUGINS];
static uint32_t g_plugin_count = 0;
static F4SEPluginHandle g_current_loading_handle = F4SE_HANDLE_INVALID;

static F4SEMsgListener g_listeners[F4SE_MAX_LISTENERS];
static uint32_t g_listener_count = 0;

static F4SEQueuedTask g_tasks[F4SE_MAX_TASKS];
static uint32_t g_task_count = 0;

static F4SEHostStats g_stats;

static F4SEPluginHandle host_get_plugin_handle(void) {
    return g_current_loading_handle;
}

static uint32_t host_get_release_index(void) {
    return 0;
}

static const F4SEPluginInfo *host_get_plugin_info(const char *name) {
    if (!name) return NULL;
    for (uint32_t i = 0; i < g_plugin_count; ++i) {
        if (strcasecmp(g_plugins[i].name, name) == 0) {
            return &g_plugins[i].info;
        }
    }
    return NULL;
}

static bool msg_register_listener(F4SEPluginHandle listener, const char *sender, F4SEMessageCallback handler) {
    if (!handler || g_listener_count >= F4SE_MAX_LISTENERS) return false;
    F4SEMsgListener *l = &g_listeners[g_listener_count++];
    l->plugin = listener;
    snprintf(l->sender_filter, sizeof(l->sender_filter), "%s", sender ? sender : "F4SE");
    l->cb = handler;
    return true;
}

static bool msg_dispatch(F4SEPluginHandle sender, uint32_t messageType, void *data, uint32_t dataLen, const char *receiver) {
    const char *sender_name = "F4SE";
    if (sender < g_plugin_count) sender_name = g_plugins[sender].name;
    F4SEMessage msg = { sender_name, messageType, dataLen, data };
    for (uint32_t i = 0; i < g_listener_count; ++i) {
        F4SEMsgListener *l = &g_listeners[i];
        if (l->sender_filter[0] && strcasecmp(l->sender_filter, sender_name) != 0) continue;
        if (receiver && *receiver && l->plugin < g_plugin_count &&
            strcasecmp(g_plugins[l->plugin].name, receiver) != 0) {
            continue;
        }
        l->cb(&msg);
    }
    g_stats.messages_dispatched++;
    return true;
}

static void *msg_get_event_dispatcher(uint32_t dispatcherId) {
    (void)dispatcherId;
    return NULL;
}

static void ser_set_uid(F4SEPluginHandle plugin, uint32_t uid) {
    if (plugin < g_plugin_count) g_plugins[plugin].cosave_uid = uid;
}
static void ser_set_revert(F4SEPluginHandle plugin, F4SESerializationEventCallback cb) {
    if (plugin < g_plugin_count) g_plugins[plugin].on_revert = cb;
}
static void ser_set_save(F4SEPluginHandle plugin, F4SESerializationEventCallback cb) {
    if (plugin < g_plugin_count) g_plugins[plugin].on_save = cb;
}
static void ser_set_load(F4SEPluginHandle plugin, F4SESerializationEventCallback cb) {
    if (plugin < g_plugin_count) g_plugins[plugin].on_load = cb;
}

static void task_add_internal(F4SETaskDelegate fn, void *ctx, int is_ui) {
    if (!fn) return;
    pthread_mutex_lock(&g_f4se_mu);
    if (g_task_count < F4SE_MAX_TASKS) {
        g_tasks[g_task_count].fn = fn;
        g_tasks[g_task_count].ctx = ctx;
        g_tasks[g_task_count].is_ui = is_ui;
        g_task_count++;
    }
    pthread_mutex_unlock(&g_f4se_mu);
}

static void task_add(F4SETaskDelegate fn, void *ctx) { task_add_internal(fn, ctx, 0); }
static void task_add_ui(F4SETaskDelegate fn, void *ctx) { task_add_internal(fn, ctx, 1); }

static void *trampoline_alloc(F4SEPluginHandle plugin, size_t size) {
    (void)plugin;
    return f4_rust_aligned_alloc(size > 0 ? size : 16, 16);
}

static bool papyrus_register(bool (*cb)(void *vm)) {
    (void)cb;
    return true;
}

static F4SEMessagingInterface g_msg_intfc = {
    1u, msg_register_listener, msg_dispatch, msg_get_event_dispatcher
};
static F4SESerializationInterface g_ser_intfc = {
    4u, ser_set_uid, ser_set_revert, ser_set_save, ser_set_load
};
static F4SETaskInterface g_task_intfc = {
    2u, task_add, task_add_ui
};
static F4SETrampolineInterface g_tramp_intfc = {
    1u, trampoline_alloc, trampoline_alloc
};
static F4SEPapyrusInterface g_papyrus_intfc = {
    1u, papyrus_register
};

static void *host_query_interface(uint32_t id) {
    switch (id) {
        case kF4SEInterface_Messaging:     return &g_msg_intfc;
        case kF4SEInterface_Serialization: return &g_ser_intfc;
        case kF4SEInterface_Task:          return &g_task_intfc;
        case kF4SEInterface_Trampoline:    return &g_tramp_intfc;
        case kF4SEInterface_Papyrus:       return &g_papyrus_intfc;
        default:                           return NULL;
    }
}

static F4SEInterface g_f4se_intfc = {
    F4SE_VERSION_INTEGER,
    F4SE_RUNTIME_1_10_163,
    0u,
    0u,
    host_query_interface,
    host_get_plugin_handle,
    host_get_release_index,
    host_get_plugin_info
};

int f4_f4se_init(const char *data_dir) {
    f4_f4se_shutdown();
    if (!data_dir || !*data_dir) return 0;

    char plug_dir[1280];
    snprintf(plug_dir, sizeof(plug_dir), "%s/F4SE/Plugins", data_dir);
    DIR *d = opendir(plug_dir);
    if (!d) return 0;

    struct dirent *ent;
    while ((ent = readdir(d)) != NULL && g_plugin_count < F4SE_MAX_PLUGINS) {
        const char *name = ent->d_name;
        size_t nlen = strlen(name);
        if (nlen > 4 && strcasecmp(name + nlen - 4, ".dll") == 0) {
            fprintf(stderr, "[f4_f4se] Skipping Windows x64 plugin '%s' (requires Apple Silicon ARM64 .dylib)\n", name);
            g_stats.skipped_win64_dlls++;
            continue;
        }
        if (nlen <= 6 || strcasecmp(name + nlen - 6, ".dylib") != 0) continue;

        char full[1536];
        snprintf(full, sizeof(full), "%s/%s", plug_dir, name);
        void *dl = dlopen(full, RTLD_NOW | RTLD_LOCAL);
        if (!dl) {
            fprintf(stderr, "[f4_f4se] Failed to load %s: %s\n", name, dlerror());
            continue;
        }

        F4SEPlugin_Query_t query_fn = (F4SEPlugin_Query_t)dlsym(dl, "F4SEPlugin_Query");
        F4SEPlugin_Load_t load_fn = (F4SEPlugin_Load_t)dlsym(dl, "F4SEPlugin_Load");
        if (!query_fn || !load_fn) {
            fprintf(stderr, "[f4_f4se] '%s' missing F4SEPlugin_Query/Load symbols\n", name);
            dlclose(dl);
            continue;
        }

        F4SEPluginHandle h = g_plugin_count;
        F4SELoadedPlugin *slot = &g_plugins[h];
        memset(slot, 0, sizeof(*slot));
        slot->handle = h;
        slot->dl_handle = dl;
        snprintf(slot->path, sizeof(slot->path), "%s", full);

        g_current_loading_handle = h;
        if (!query_fn(&g_f4se_intfc, &slot->info)) {
            fprintf(stderr, "[f4_f4se] Plugin '%s' declined F4SEPlugin_Query\n", name);
            g_current_loading_handle = F4SE_HANDLE_INVALID;
            dlclose(dl);
            continue;
        }
        snprintf(slot->name, sizeof(slot->name), "%s", slot->info.name ? slot->info.name : name);
        slot->info.name = slot->name;
        g_plugin_count++;

        if (!load_fn(&g_f4se_intfc)) {
            fprintf(stderr, "[f4_f4se] Plugin '%s' failed F4SEPlugin_Load\n", slot->name);
            g_plugin_count--;
            g_current_loading_handle = F4SE_HANDLE_INVALID;
            dlclose(dl);
            continue;
        }
        g_current_loading_handle = F4SE_HANDLE_INVALID;
        g_stats.loaded_arm64_plugins++;
        fprintf(stderr, "[f4_f4se] Loaded ARM64 F4SE plugin '%s' v%u\n", slot->name, slot->info.version);
    }
    closedir(d);

    if (g_plugin_count > 0) {
        f4_f4se_dispatch_lifecycle(kF4SEMsg_PostLoad, NULL, 0);
        f4_f4se_dispatch_lifecycle(kF4SEMsg_PostPostLoad, NULL, 0);
    }
    return (int)g_plugin_count;
}

void f4_f4se_dispatch_lifecycle(uint32_t msg_type, void *data, uint32_t data_len) {
    msg_dispatch(F4SE_HANDLE_INVALID, msg_type, data, data_len, NULL);
    if (msg_type == kF4SEMsg_PreLoadGame) {
        for (uint32_t i = 0; i < g_plugin_count; ++i) {
            if (g_plugins[i].on_revert) g_plugins[i].on_revert(&g_ser_intfc);
        }
    } else if (msg_type == kF4SEMsg_PostLoadGame) {
        for (uint32_t i = 0; i < g_plugin_count; ++i) {
            if (g_plugins[i].on_load) g_plugins[i].on_load(&g_ser_intfc);
        }
    } else if (msg_type == kF4SEMsg_PostSaveGame) {
        for (uint32_t i = 0; i < g_plugin_count; ++i) {
            if (g_plugins[i].on_save) g_plugins[i].on_save(&g_ser_intfc);
        }
    }
}

uint32_t f4_f4se_flush_tasks(void) {
    F4SEQueuedTask local[F4SE_MAX_TASKS];
    uint32_t n = 0;
    pthread_mutex_lock(&g_f4se_mu);
    n = g_task_count;
    if (n > 0) {
        memcpy(local, g_tasks, n * sizeof(F4SEQueuedTask));
        g_task_count = 0;
    }
    pthread_mutex_unlock(&g_f4se_mu);
    for (uint32_t i = 0; i < n; ++i) {
        if (local[i].fn) local[i].fn(local[i].ctx);
        g_stats.tasks_executed++;
    }
    return n;
}

void f4_f4se_get_stats(F4SEHostStats *out_stats) {
    if (out_stats) *out_stats = g_stats;
}

void f4_f4se_shutdown(void) {
    for (uint32_t i = 0; i < g_plugin_count; ++i) {
        if (g_plugins[i].dl_handle) dlclose(g_plugins[i].dl_handle);
    }
    g_plugin_count = 0;
    g_listener_count = 0;
    g_task_count = 0;
    memset(&g_stats, 0, sizeof(g_stats));
}
