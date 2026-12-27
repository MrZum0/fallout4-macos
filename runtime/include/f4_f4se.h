#ifndef F4_F4SE_H
#define F4_F4SE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Native Apple Silicon ARM64 Fallout 4 Script Extender (F4SE 0.6.23 / FO4 1.10.163) Plugin ABI */
#define F4SE_VERSION_INTEGER        0x00060170u /* 0.6.23 */
#define F4SE_RUNTIME_1_10_163       0x010A0A30u /* 1.10.163.0 */
#define F4SE_PLUGIN_INFO_VERSION    1u

typedef uint32_t F4SEPluginHandle;
#define F4SE_HANDLE_INVALID         0xFFFFFFFFu

enum F4SEInterfaceID {
    kF4SEInterface_Invalid = 0,
    kF4SEInterface_Messaging = 1,
    kF4SEInterface_Scaleform = 2,
    kF4SEInterface_Papyrus = 3,
    kF4SEInterface_Serialization = 4,
    kF4SEInterface_Task = 5,
    kF4SEInterface_Object = 6,
    kF4SEInterface_Trampoline = 7,
};

enum F4SEMessageType {
    kF4SEMsg_PostLoad = 0,
    kF4SEMsg_PostPostLoad = 1,
    kF4SEMsg_PreLoadGame = 2,
    kF4SEMsg_PostLoadGame = 3,
    kF4SEMsg_PreSaveGame = 4,
    kF4SEMsg_PostSaveGame = 5,
    kF4SEMsg_DeleteGame = 6,
    kF4SEMsg_InputLoaded = 7,
    kF4SEMsg_NewGame = 8,
    kF4SEMsg_GameLoaded = 9,
    kF4SEMsg_GameDataReady = 10,
};

typedef struct F4SEPluginInfo {
    uint32_t infoVersion;
    const char *name;
    uint32_t version;
} F4SEPluginInfo;

typedef struct F4SEMessage {
    const char *sender;
    uint32_t type;
    uint32_t dataLen;
    void *data;
} F4SEMessage;

typedef void (*F4SEMessageCallback)(F4SEMessage *msg);

typedef struct F4SEMessagingInterface {
    uint32_t interfaceVersion;
    bool (*RegisterListener)(F4SEPluginHandle listener, const char *sender, F4SEMessageCallback handler);
    bool (*Dispatch)(F4SEPluginHandle sender, uint32_t messageType, void *data, uint32_t dataLen, const char *receiver);
    void *(*GetEventDispatcher)(uint32_t dispatcherId);
} F4SEMessagingInterface;

typedef struct F4SESerializationInterface F4SESerializationInterface;
typedef void (*F4SESerializationEventCallback)(const F4SESerializationInterface *intfc);

struct F4SESerializationInterface {
    uint32_t version;
    void (*SetUniqueID)(F4SEPluginHandle plugin, uint32_t uid);
    void (*SetRevertCallback)(F4SEPluginHandle plugin, F4SESerializationEventCallback cb);
    void (*SetSaveCallback)(F4SEPluginHandle plugin, F4SESerializationEventCallback cb);
    void (*SetLoadCallback)(F4SEPluginHandle plugin, F4SESerializationEventCallback cb);
};

typedef void (*F4SETaskDelegate)(void *ctx);

typedef struct F4SETaskInterface {
    uint32_t interfaceVersion;
    void (*AddTask)(F4SETaskDelegate fn, void *ctx);
    void (*AddUITask)(F4SETaskDelegate fn, void *ctx);
} F4SETaskInterface;

typedef struct F4SETrampolineInterface {
    uint32_t interfaceVersion;
    void *(*AllocateFromBranchPool)(F4SEPluginHandle plugin, size_t size);
    void *(*AllocateFromLocalPool)(F4SEPluginHandle plugin, size_t size);
} F4SETrampolineInterface;

typedef struct F4SEPapyrusInterface {
    uint32_t interfaceVersion;
    bool (*Register)(bool (*cb)(void *vm));
} F4SEPapyrusInterface;

typedef struct F4SEInterface {
    uint32_t f4seVersion;
    uint32_t runtimeVersion;
    uint32_t editorVersion;
    uint32_t isEditor;
    void *(*QueryInterface)(uint32_t id);
    F4SEPluginHandle (*GetPluginHandle)(void);
    uint32_t (*GetReleaseIndex)(void);
    const F4SEPluginInfo *(*GetPluginInfo)(const char *name);
} F4SEInterface;

typedef bool (*F4SEPlugin_Query_t)(const F4SEInterface *f4se, F4SEPluginInfo *info);
typedef bool (*F4SEPlugin_Load_t)(const F4SEInterface *f4se);

typedef struct F4SEHostStats {
    uint32_t loaded_arm64_plugins;
    uint32_t skipped_win64_dlls;
    uint32_t messages_dispatched;
    uint32_t tasks_executed;
} F4SEHostStats;

int f4_f4se_init(const char *data_dir);
void f4_f4se_shutdown(void);
void f4_f4se_dispatch_lifecycle(uint32_t msg_type, void *data, uint32_t data_len);
uint32_t f4_f4se_flush_tasks(void);
void f4_f4se_get_stats(F4SEHostStats *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* F4_F4SE_H */
