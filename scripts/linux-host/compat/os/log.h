// Linux shim for <os/log.h>: logging goes to stderr.
#pragma once
#include <stdio.h>
typedef void *os_log_t;
typedef unsigned char os_log_type_t;
#define OS_LOG_TYPE_DEFAULT 0x00
#define OS_LOG_TYPE_INFO 0x01
#define OS_LOG_TYPE_DEBUG 0x02
#define OS_LOG_TYPE_ERROR 0x10
#define OS_LOG_TYPE_FAULT 0x11
#define OS_LOG_DEFAULT ((os_log_t)0)
static inline os_log_t os_log_create(const char *subsystem, const char *category) { (void)subsystem; (void)category; return (os_log_t)1; }
#define os_log_with_type(log, type, ...) ((void)(log), (void)(type), fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
#define os_log(log, ...) os_log_with_type(log, OS_LOG_TYPE_DEFAULT, __VA_ARGS__)
#define os_log_info(log, ...) os_log_with_type(log, OS_LOG_TYPE_INFO, __VA_ARGS__)
#define os_log_debug(log, ...) os_log_with_type(log, OS_LOG_TYPE_DEBUG, __VA_ARGS__)
#define os_log_error(log, ...) os_log_with_type(log, OS_LOG_TYPE_ERROR, __VA_ARGS__)
#define os_log_fault(log, ...) os_log_with_type(log, OS_LOG_TYPE_FAULT, __VA_ARGS__)
