#ifndef SMITHERS_H
#define SMITHERS_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Opaque types
typedef struct smithers_session* smithers_session_t;
typedef struct smithers_stream* smithers_stream_t;
typedef struct smithers_tool_exec* smithers_tool_exec_t;

// Message roles
typedef enum {
    SMITHERS_ROLE_USER = 0,
    SMITHERS_ROLE_ASSISTANT = 1,
    SMITHERS_ROLE_SYSTEM = 2
} smithers_role_e;

// Chunk types for streaming
typedef struct {
    const char* text;
    size_t len;
    bool is_tool_call;
    const char* tool_name;
    const char* tool_input;
} smithers_chunk_t;

// Tool result
typedef struct {
    bool success;
    const char* output;
    size_t output_len;
} smithers_tool_result_t;

// Session management
smithers_session_t smithers_session_new(const char* db_path);
void smithers_session_free(smithers_session_t session);

// Messages
int64_t smithers_add_message(smithers_session_t session, smithers_role_e role, const char* content);
void smithers_clear_messages(smithers_session_t session);

// Agent streaming
smithers_stream_t smithers_send_message(
    smithers_session_t session,
    const char* message,
    const char* api_key
);
bool smithers_stream_poll(smithers_stream_t stream, smithers_chunk_t* out);
void smithers_stream_free(smithers_stream_t stream);

// Tool execution
smithers_tool_exec_t smithers_execute_tool(const char* name, const char* input_json);
bool smithers_tool_poll(smithers_tool_exec_t exec, smithers_tool_result_t* out);
void smithers_tool_free(smithers_tool_exec_t exec);

#ifdef __cplusplus
}
#endif

#endif // SMITHERS_H
