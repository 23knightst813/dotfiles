#define _POSIX_C_SOURCE 200809L

#include <dbus/dbus.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/signalfd.h>
#include <unistd.h>

#define AGENT_PATH "/org/caelestia/bt_agent"
#define CAPABILITY "NoInputNoOutput"

static const char *INTROSPECT_XML =
    "<!DOCTYPE node PUBLIC \"-//freedesktop//DTD D-BUS Object Introspection 1.0//EN\"\n"
    "\"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd\">\n"
    "<node>\n"
    "  <interface name=\"org.freedesktop.DBus.Introspectable\">\n"
    "    <method name=\"Introspect\">\n"
    "      <arg type=\"s\" direction=\"out\"/>\n"
    "    </method>\n"
    "  </interface>\n"
    "  <interface name=\"org.bluez.Agent1\">\n"
    "    <method name=\"Release\"/>\n"
    "    <method name=\"RequestPinCode\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"s\" name=\"pincode\" direction=\"out\"/>\n"
    "    </method>\n"
    "    <method name=\"DisplayPinCode\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"s\" name=\"pincode\" direction=\"in\"/>\n"
    "    </method>\n"
    "    <method name=\"RequestPasskey\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"u\" name=\"passkey\" direction=\"out\"/>\n"
    "    </method>\n"
    "    <method name=\"DisplayPasskey\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"u\" name=\"passkey\" direction=\"in\"/>\n"
    "      <arg type=\"q\" name=\"entered\" direction=\"in\"/>\n"
    "    </method>\n"
    "    <method name=\"RequestConfirmation\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"u\" name=\"passkey\" direction=\"in\"/>\n"
    "    </method>\n"
    "    <method name=\"RequestAuthorization\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "    </method>\n"
    "    <method name=\"AuthorizeService\">\n"
    "      <arg type=\"o\" name=\"device\" direction=\"in\"/>\n"
    "      <arg type=\"s\" name=\"uuid\" direction=\"in\"/>\n"
    "    </method>\n"
    "    <method name=\"Cancel\"/>\n"
    "  </interface>\n"
    "</node>\n";

struct agent_state {
    bool need_register;
};

static DBusHandlerResult agent_message_handler(DBusConnection *conn, DBusMessage *msg, void *user_data) {
    (void)user_data;

    if (dbus_message_get_type(msg) != DBUS_MESSAGE_TYPE_METHOD_CALL) {
        return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    }

    const char *iface = dbus_message_get_interface(msg);
    const char *member = dbus_message_get_member(msg);
    if (!member) {
        return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    }

    DBusMessage *reply = NULL;

    if (iface && strcmp(iface, "org.freedesktop.DBus.Introspectable") == 0 && strcmp(member, "Introspect") == 0) {
        reply = dbus_message_new_method_return(msg);
        if (reply) {
            dbus_message_append_args(reply, DBUS_TYPE_STRING, &INTROSPECT_XML, DBUS_TYPE_INVALID);
        }
    } else if (!iface || strcmp(iface, "org.bluez.Agent1") == 0) {
        if (strcmp(member, "RequestPinCode") == 0) {
            const char *pin = "0000";
            reply = dbus_message_new_method_return(msg);
            if (reply) {
                dbus_message_append_args(reply, DBUS_TYPE_STRING, &pin, DBUS_TYPE_INVALID);
            }
        } else if (strcmp(member, "RequestPasskey") == 0) {
            dbus_uint32_t passkey = 0;
            reply = dbus_message_new_method_return(msg);
            if (reply) {
                dbus_message_append_args(reply, DBUS_TYPE_UINT32, &passkey, DBUS_TYPE_INVALID);
            }
        } else if (strcmp(member, "DisplayPinCode") == 0 ||
                   strcmp(member, "DisplayPasskey") == 0 ||
                   strcmp(member, "RequestConfirmation") == 0 ||
                   strcmp(member, "RequestAuthorization") == 0 ||
                   strcmp(member, "AuthorizeService") == 0 ||
                   strcmp(member, "Cancel") == 0 ||
                   strcmp(member, "Release") == 0) {
            if (!dbus_message_get_no_reply(msg)) {
                reply = dbus_message_new_method_return(msg);
            }
        } else {
            return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
        }
    } else {
        return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    }

    if (reply) {
        dbus_connection_send(conn, reply, NULL);
        dbus_message_unref(reply);
    }

    return DBUS_HANDLER_RESULT_HANDLED;
}

static DBusHandlerResult name_owner_filter(DBusConnection *conn, DBusMessage *msg, void *user_data) {
    (void)conn;
    struct agent_state *state = user_data;

    if (!dbus_message_is_signal(msg, "org.freedesktop.DBus", "NameOwnerChanged")) {
        return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    }

    const char *name = NULL;
    const char *old_owner = NULL;
    const char *new_owner = NULL;
    if (dbus_message_get_args(msg, NULL,
                              DBUS_TYPE_STRING, &name,
                              DBUS_TYPE_STRING, &old_owner,
                              DBUS_TYPE_STRING, &new_owner,
                              DBUS_TYPE_INVALID)) {
        if (name && strcmp(name, "org.bluez") == 0 && new_owner && new_owner[0] != '\0') {
            state->need_register = true;
        }
    }

    return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
}

static void register_agent(DBusConnection *conn) {
    DBusError err;
    dbus_error_init(&err);

    const char *path = AGENT_PATH;
    const char *cap = CAPABILITY;

    DBusMessage *msg = dbus_message_new_method_call(
        "org.bluez", "/org/bluez", "org.bluez.AgentManager1", "RegisterAgent");
    if (!msg) {
        return;
    }
    dbus_message_append_args(msg,
                             DBUS_TYPE_OBJECT_PATH, &path,
                             DBUS_TYPE_STRING, &cap,
                             DBUS_TYPE_INVALID);
    DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 5000, &err);
    dbus_message_unref(msg);
    if (reply) {
        dbus_message_unref(reply);
    } else if (dbus_error_is_set(&err)) {
        bool already = dbus_error_has_name(&err, "org.bluez.Error.AlreadyExists");
        if (!already) {
            fprintf(stderr, "bt-agent: RegisterAgent failed: %s: %s\n", err.name, err.message);
            dbus_error_free(&err);
            return;
        }
        dbus_error_free(&err);
    }

    msg = dbus_message_new_method_call(
        "org.bluez", "/org/bluez", "org.bluez.AgentManager1", "RequestDefaultAgent");
    if (!msg) {
        return;
    }
    dbus_message_append_args(msg, DBUS_TYPE_OBJECT_PATH, &path, DBUS_TYPE_INVALID);
    reply = dbus_connection_send_with_reply_and_block(conn, msg, 5000, &err);
    dbus_message_unref(msg);
    if (reply) {
        dbus_message_unref(reply);
    } else if (dbus_error_is_set(&err)) {
        fprintf(stderr, "bt-agent: RequestDefaultAgent failed: %s: %s\n", err.name, err.message);
        dbus_error_free(&err);
    }
}

static void unregister_agent(DBusConnection *conn) {
    DBusError err;
    dbus_error_init(&err);

    const char *path = AGENT_PATH;
    DBusMessage *msg = dbus_message_new_method_call(
        "org.bluez", "/org/bluez", "org.bluez.AgentManager1", "UnregisterAgent");
    if (!msg) {
        return;
    }
    dbus_message_append_args(msg, DBUS_TYPE_OBJECT_PATH, &path, DBUS_TYPE_INVALID);
    DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 2000, &err);
    dbus_message_unref(msg);
    if (reply) {
        dbus_message_unref(reply);
    }
    if (dbus_error_is_set(&err)) {
        dbus_error_free(&err);
    }
}

int main(void) {
    sigset_t sigmask;
    sigemptyset(&sigmask);
    sigaddset(&sigmask, SIGINT);
    sigaddset(&sigmask, SIGTERM);
    if (sigprocmask(SIG_BLOCK, &sigmask, NULL) < 0) {
        perror("bt-agent: sigprocmask");
        return 1;
    }

    int sfd = signalfd(-1, &sigmask, SFD_CLOEXEC | SFD_NONBLOCK);
    if (sfd < 0) {
        perror("bt-agent: signalfd");
        return 1;
    }

    DBusError err;
    dbus_error_init(&err);
    DBusConnection *conn = dbus_bus_get(DBUS_BUS_SYSTEM, &err);
    if (!conn || dbus_error_is_set(&err)) {
        fprintf(stderr, "bt-agent: system bus connect failed: %s\n",
                dbus_error_is_set(&err) ? err.message : "unknown error");
        dbus_error_free(&err);
        close(sfd);
        return 1;
    }
    dbus_connection_set_exit_on_disconnect(conn, FALSE);

    static const DBusObjectPathVTable vtable = {
        .unregister_function = NULL,
        .message_function = agent_message_handler,
    };

    struct agent_state state = { .need_register = false };

    if (!dbus_connection_register_object_path(conn, AGENT_PATH, &vtable, &state)) {
        fprintf(stderr, "bt-agent: failed to register object path\n");
        dbus_connection_unref(conn);
        close(sfd);
        return 1;
    }

    if (!dbus_connection_add_filter(conn, name_owner_filter, &state, NULL)) {
        fprintf(stderr, "bt-agent: failed to add filter\n");
        dbus_connection_unregister_object_path(conn, AGENT_PATH);
        dbus_connection_unref(conn);
        close(sfd);
        return 1;
    }

    dbus_bus_add_match(
        conn,
        "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',"
        "member='NameOwnerChanged',arg0='org.bluez'",
        &err);
    if (dbus_error_is_set(&err)) {
        fprintf(stderr, "bt-agent: add_match failed: %s\n", err.message);
        dbus_error_free(&err);
    }

    if (dbus_bus_name_has_owner(conn, "org.bluez", &err)) {
        state.need_register = true;
    } else if (dbus_error_is_set(&err)) {
        dbus_error_free(&err);
    }

    int dbus_fd = -1;
    if (!dbus_connection_get_unix_fd(conn, &dbus_fd) || dbus_fd < 0) {
        fprintf(stderr, "bt-agent: failed to get D-Bus unix fd\n");
        dbus_connection_remove_filter(conn, name_owner_filter, &state);
        dbus_connection_unregister_object_path(conn, AGENT_PATH);
        dbus_connection_unref(conn);
        close(sfd);
        return 1;
    }

    for (;;) {
        while (dbus_connection_dispatch(conn) == DBUS_DISPATCH_DATA_REMAINS) {
            /* drain incoming queue */
        }

        if (state.need_register) {
            state.need_register = false;
            register_agent(conn);
            continue;
        }

        dbus_connection_flush(conn);
        if (!dbus_connection_get_is_connected(conn)) {
            break;
        }

        struct pollfd pfds[2] = {
            { .fd = sfd, .events = POLLIN, .revents = 0 },
            { .fd = dbus_fd, .events = POLLIN, .revents = 0 },
        };

        int ret = poll(pfds, 2, -1);
        if (ret < 0) {
            if (errno == EINTR) {
                continue;
            }
            perror("bt-agent: poll");
            break;
        }

        if (pfds[0].revents & POLLIN) {
            break;
        }

        if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR)) {
            if (!dbus_connection_read_write(conn, 0)) {
                break;
            }
        }
    }

    if (dbus_connection_get_is_connected(conn)) {
        unregister_agent(conn);
        dbus_connection_flush(conn);
    }

    dbus_connection_remove_filter(conn, name_owner_filter, &state);
    dbus_connection_unregister_object_path(conn, AGENT_PATH);
    dbus_connection_unref(conn);
    close(sfd);
    return 0;
}
