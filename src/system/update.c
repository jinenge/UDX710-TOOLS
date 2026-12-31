/**
 * @file update.c
 * @brief OTA更新系统实现
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include "update.h"
#include "exec_utils.h"
#include "mongoose.h"

/* 获取当前版本 */
const char* update_get_version(void) {
    return FIRMWARE_VERSION;
}

static int read_version_number(const char **cursor) {
    int value = 0;
    while (**cursor >= '0' && **cursor <= '9') {
        value = value * 10 + (**cursor - '0');
        (*cursor)++;
    }
    if (**cursor == '.') {
        (*cursor)++;
    }
    return value;
}

/* 语义化版本比较：a > b 返回 1，a < b 返回 -1，相等返回 0。 */
int update_compare_versions(const char *a, const char *b) {
    const char *pa = a ? a : "";
    const char *pb = b ? b : "";

    if (*pa == 'v' || *pa == 'V') pa++;
    if (*pb == 'v' || *pb == 'V') pb++;

    for (int i = 0; i < 3; i++) {
        int na = read_version_number(&pa);
        int nb = read_version_number(&pb);
        if (na != nb) return na > nb ? 1 : -1;
    }
    return 0;
}

/* GitHub 附件在部分网络下无法直连，统一拼接进恩哥加速站。 */
static int host_is_github(const char *url) {
    const char *scheme_end = strstr(url, "://");
    const char *host = scheme_end ? scheme_end + 3 : url;
    const char *host_end = strchr(host, '/');
    size_t host_len = host_end ? (size_t)(host_end - host) : strlen(host);

    /* GitHub API 不经过下载加速站，避免 API 响应被代理改写。 */
    if (host_len == 13 && strncasecmp(host, "api.github.com", host_len) == 0) return 0;

    if (host_len == 10 && strncasecmp(host, "github.com", host_len) == 0) return 1;
    if (host_len > 11 && strncasecmp(host + host_len - 11, ".github.com", 11) == 0) return 1;
    if (host_len > 22 && strncasecmp(host + host_len - 22, ".githubusercontent.com", 22) == 0) return 1;
    if (host_len == 21 && strncasecmp(host, "githubusercontent.com", host_len) == 0) return 1;
    return 0;
}

static void accelerate_github_url(const char *input, char *output, size_t output_size) {
    const char *proxy = "https://github.jinenge.us.kg/";

    if (!input || !output || output_size == 0) return;

    if (strncasecmp(input, proxy, strlen(proxy)) == 0 || !host_is_github(input)) {
        snprintf(output, output_size, "%s", input);
        return;
    }

    snprintf(output, output_size, "%s%s", proxy, input);
}

/* 从URL下载更新包 */
int update_download(const char *url) {
    char output[1024];
    char download_url[2048];

    if (!url || strlen(url) == 0) {
        return -1;
    }

    accelerate_github_url(url, download_url, sizeof(download_url));

    /* 清理旧文件 */
    update_cleanup();

    /* 先走进恩哥加速站；加速站不可用时自动回退原始 GitHub 地址。 */
    const char *candidate_urls[2] = { download_url, url };
    int ret = -1;

    for (int i = 0; i < 2 && ret != 0; i++) {
        if (i > 0 && strcmp(candidate_urls[0], candidate_urls[1]) == 0) {
            continue;
        }

        ret = run_command(output, sizeof(output), "curl", "-k", "-s", "-L",
                          "--connect-timeout", "10", "--max-time", "180",
                          "-o", UPDATE_ZIP_PATH, candidate_urls[i], NULL);
        if (ret != 0) {
            ret = run_command(output, sizeof(output), "wget", "--no-check-certificate", "-q",
                             "--timeout=20", "--tries=1",
                             "-O", UPDATE_ZIP_PATH, candidate_urls[i], NULL);
        }
    }

    if (ret != 0) {
        return -1;
    }
    
    /* 检查文件是否存在 */
    struct stat st;
    if (stat(UPDATE_ZIP_PATH, &st) != 0 || st.st_size == 0) {
        return -1;
    }
    
    return 0;
}

/* 解压更新包 */
int update_extract(void) {
    char output[2048];
    struct stat st;

    /* 检查ZIP文件是否存在 */
    if (stat(UPDATE_ZIP_PATH, &st) != 0) {
        return -1;
    }
    
    /* 创建解压目录 */
    run_command(output, sizeof(output), "rm", "-rf", UPDATE_EXTRACT_DIR, NULL);
    run_command(output, sizeof(output), "mkdir", "-p", UPDATE_EXTRACT_DIR, NULL);
    
    /* 解压ZIP - 优先使用unzip，失败则尝试busybox unzip */
    int ret = run_command(output, sizeof(output), "unzip", "-o", UPDATE_ZIP_PATH, "-d", UPDATE_EXTRACT_DIR, NULL);
    if (ret != 0) {
        ret = run_command(output, sizeof(output), "busybox", "unzip", "-o", UPDATE_ZIP_PATH, "-d", UPDATE_EXTRACT_DIR, NULL);
        if (ret != 0) {
            return -1;
        }
    }
    
    return 0;
}


/* 执行安装脚本 */
int update_install(char *output, size_t size) {
    struct stat st;
    
    /* 检查安装脚本是否存在 */
    if (stat(UPDATE_INSTALL_SCRIPT, &st) != 0) {
        snprintf(output, size, "安装脚本不存在");
        return -1;
    }
    
    /* 添加执行权限 */
    run_command(output, size, "chmod", "+x", UPDATE_INSTALL_SCRIPT, NULL);
    
    /* 执行安装脚本 */
    if (run_command(output, size, "sh", UPDATE_INSTALL_SCRIPT, NULL) != 0) {
        return -1;
    }
    
    return 0;
}

/* 清理更新临时文件 */
void update_cleanup(void) {
    char output[256];
    run_command(output, sizeof(output), "rm", "-rf", UPDATE_ZIP_PATH, NULL);
    run_command(output, sizeof(output), "rm", "-rf", UPDATE_EXTRACT_DIR, NULL);
}

/* 检查远程版本 - 使用mongoose JSON API解析响应 */
int update_check_version(const char *check_url, update_info_t *info) {
    char output[4096];
    
    if (!check_url || !info) {
        return -1;
    }
    
    memset(info, 0, sizeof(update_info_t));
    
    /* 优先使用curl获取版本信息，失败再用wget */
    int ret = run_command(output, sizeof(output), "curl", "-k", "-s", "-L", check_url, NULL);
    if (ret != 0) {
        ret = run_command(output, sizeof(output), "wget", "--no-check-certificate", "-q", "-O", "-", check_url, NULL);
        if (ret != 0) {
            return -1;
        }
    }
    
    /* 使用mongoose JSON API解析 */
    struct mg_str json = mg_str(output);
    
    /* GitHub Releases 使用 tag_name；兼容旧版 version.json 的 version 字段。 */
    char *version = mg_json_get_str(json, "$.tag_name");
    if (!version) {
        version = mg_json_get_str(json, "$.version");
    }
    if (version) {
        strncpy(info->version, version, sizeof(info->version) - 1);
        free(version);
    }

    /* 优先取 ZIP 附件，其次 Release 页面，最后兼容旧字段 url。 */
    char *url = mg_json_get_str(json, "$.assets[0].browser_download_url");
    if (!url) {
        url = mg_json_get_str(json, "$.html_url");
    }
    if (!url) {
        url = mg_json_get_str(json, "$.url");
    }
    if (url) {
        char accelerated_url[1024];
        accelerate_github_url(url, accelerated_url, sizeof(accelerated_url));
        strncpy(info->url, accelerated_url, sizeof(info->url) - 1);
        info->url[sizeof(info->url) - 1] = '\0';
        free(url);
    }

    /* GitHub Releases 使用 body；兼容旧版 changelog 字段。 */
    char *changelog = mg_json_get_str(json, "$.body");
    if (!changelog) {
        changelog = mg_json_get_str(json, "$.changelog");
    }
    if (changelog) {
        strncpy(info->changelog, changelog, sizeof(info->changelog) - 1);
        free(changelog);
    }
    
    /* 提取size字段 */
    info->size = (size_t)mg_json_get_long(json, "$.size", 0);
    
    /* 提取required字段 */
    bool required = false;
    mg_json_get_bool(json, "$.required", &required);
    info->required = required ? 1 : 0;
    
    if (strlen(info->version) == 0) {
        return -1;
    }
    
    return 0;
}


/* 获取嵌入的版本检查URL */
const char* update_get_embedded_url(void) {
    return UPDATE_CHECK_URL;
}
