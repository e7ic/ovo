// Prevent console window in addition to Slint window in Windows release builds when, e.g., starting the app via file manager. Ignored on other platforms.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod proxy;

use std::error::Error;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::rc::Rc;
use i_slint_backend_winit::WinitWindowAccessor;
use i_slint_backend_winit::winit::window::ResizeDirection;
use slint::{Model, VecModel, SharedString, StyledText};
use serde::{Deserialize, Serialize};
use proxy::server::{ProxyConfig, ProxyServer, Rule};
use proxy::ca::{CaInfo, CertificateAuthority};

const MAX_PROXY_LOG_ENTRIES: usize = 1000;
const MAX_API_HISTORY_ENTRIES: usize = 200;
const MAX_LOG_BATCH_SIZE: usize = 64;

mod ui {
    slint::include_modules!();
}
use ui::*;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PersistedRule {
    id: String,
    domain: String,
    target: String,
    protocol: String,
    enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct RuleStore {
    rules: Vec<PersistedRule>,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(default)]
struct ProxySettings {
    cors_enabled: bool,
    https_enabled: bool,
    auto_generate_certificates: bool,
}

impl Default for ProxySettings {
    fn default() -> Self {
        Self {
            cors_enabled: true,
            https_enabled: true,
            auto_generate_certificates: true,
        }
    }
}

impl ProxySettings {
    fn proxy_config(self) -> ProxyConfig {
        ProxyConfig {
            cors_enabled: self.cors_enabled,
            https_enabled: self.https_enabled,
        }
    }
}

/// 设置 Windows DPI 感知以改善字体渲染
#[cfg(target_os = "windows")]
fn set_dpi_awareness() {
    use winapi::um::shellscalingapi::{SetProcessDpiAwareness, PROCESS_PER_MONITOR_DPI_AWARE};

    unsafe {
        // 设置进程为每监视器 DPI 感知
        // 这样可以确保在高 DPI 显示器上字体清晰
        let _ = SetProcessDpiAwareness(PROCESS_PER_MONITOR_DPI_AWARE);
    }
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn Error>> {
    // Windows 平台：设置 DPI 感知
    #[cfg(target_os = "windows")]
    set_dpi_awareness();

    // 强制使用 Skia 渲染器以获得最佳字体质量
    // Skia 是 Google Chrome 使用的渲染引擎
    // 强制使用 Skia 渲染器以获得最佳字体质量
    // Skia 是 Google Chrome 使用的渲染引擎
    // unsafe {
    //    std::env::set_var("SLINT_BACKEND", "winit-skia");
    // }

    let ui = AppWindow::new()?;

    #[cfg(target_os = "macos")]
    ui.set_is_macos(true);
    
    // Create channel for logs
    let (log_sender, mut log_receiver) = tokio::sync::mpsc::channel(100);
    
    let proxy_server = Arc::new(ProxyServer::new(log_sender));
    let proxy_running = Arc::new(Mutex::new(false));

    let proxy_settings = load_proxy_settings();
    ui.set_cors_enabled(proxy_settings.cors_enabled);
    ui.set_https_enabled(proxy_settings.https_enabled);
    ui.set_auto_generate_certificates(proxy_settings.auto_generate_certificates);
    proxy_server.update_config(proxy_settings.proxy_config());

    ui.on_update_proxy_settings({
        let proxy_server = proxy_server.clone();
        move |cors_enabled, https_enabled, auto_generate_certificates| {
            let settings = ProxySettings {
                cors_enabled,
                https_enabled,
                auto_generate_certificates,
            };
            proxy_server.update_config(settings.proxy_config());
            persist_proxy_settings(settings);
        }
    });

    // Logs Model
    let logs_model = Rc::new(VecModel::default());
    ui.set_logs(logs_model.clone().into());

    // Handle incoming logs
    let ui_handle = ui.as_weak();
    tokio::spawn(async move {
        while let Some(event) = log_receiver.recv().await {
            let mut events = Vec::with_capacity(MAX_LOG_BATCH_SIZE);
            events.push(event);
            while events.len() < MAX_LOG_BATCH_SIZE {
                match log_receiver.try_recv() {
                    Ok(event) => events.push(event),
                    Err(_) => break,
                }
            }

            let ui_handle = ui_handle.clone();
            let _ = slint::invoke_from_event_loop(move || {
                if let Some(ui) = ui_handle.upgrade() {
                    let logs_model = ui.get_logs();
                    if let Some(vec_model) = logs_model.as_any().downcast_ref::<VecModel<LogEntry>>() {
                        for event in events {
                            vec_model.insert(0, LogEntry {
                                time: SharedString::from(&event.time),
                                method: SharedString::from(&event.method),
                                protocol: SharedString::from(&event.protocol),
                                url: SharedString::from(&event.url),
                                status: SharedString::from(&event.status),
                                status_code: event.status_code,
                            });
                        }
                        while vec_model.row_count() > MAX_PROXY_LOG_ENTRIES {
                            vec_model.remove(MAX_PROXY_LOG_ENTRIES);
                        }
                    }
                }
            });
        }
    });

    let logs_model_clone = logs_model.clone();
    ui.on_clear_logs(move || {
        while logs_model_clone.row_count() > 0 {
            logs_model_clone.remove(0);
        }
    });

    // 检测并设置平台类型
    #[cfg(target_os = "macos")]
    {
        ui.set_is_macos(true);
    }

    #[cfg(not(target_os = "macos"))]
    {
        ui.set_is_macos(false);
        // 注意：窗口装饰已通过 app-window.slint 中的 no-frame: true 移除
    }

    ui.on_toggle_theme({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.set_dark_mode(!ui.get_dark_mode());
        }
    });

    ui.on_request_increase_value({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.set_counter(ui.get_counter() + 1);
        }
    });

    // 最小化窗口
    ui.on_minimize_window({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.window().set_minimized(true);
        }
    });

    ui.on_validate_target_port(|target| is_valid_port(&target));

    // 最大化/恢复窗口
    ui.on_maximize_window({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            let window = ui.window();
            let is_maximized = window.is_maximized();
            window.set_maximized(!is_maximized);
            !is_maximized  // 返回新的最大化状态
        }
    });

    // 切换全屏
    ui.on_toggle_fullscreen({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            let window = ui.window();
            window.with_winit_window(|winit_window| {
                let is_fullscreen = winit_window.fullscreen().is_some();
                if is_fullscreen {
                    winit_window.set_fullscreen(None);
                } else {
                    winit_window.set_fullscreen(Some(i_slint_backend_winit::winit::window::Fullscreen::Borderless(None)));
                }
            });
        }
    });

    // 关闭窗口
    ui.on_close_window({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.window().hide().ok();
            std::process::exit(0);
        }
    });

    // 开始拖动窗口
    ui.on_start_drag_window({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.window().with_winit_window(|winit_window| {
                let _ = winit_window.drag_window();
            });
        }
    });

    // 开始调整窗口大小
    ui.on_start_resize_window({
        let ui_handle = ui.as_weak();
        move |direction: i32| {
            let ui = ui_handle.unwrap();

            // 将整数方向转换为 ResizeDirection 枚举
            let resize_direction = match direction {
                0 => ResizeDirection::East,       // 右
                1 => ResizeDirection::North,      // 上
                2 => ResizeDirection::NorthEast,  // 右上
                3 => ResizeDirection::NorthWest,  // 左上
                4 => ResizeDirection::South,      // 下
                5 => ResizeDirection::SouthEast,  // 右下
                6 => ResizeDirection::SouthWest,  // 左下
                7 => ResizeDirection::West,       // 左
                _ => return,  // 无效方向，忽略
            };

            ui.window().with_winit_window(|winit_window| {
                let _ = winit_window.drag_resize_window(resize_direction);
            });
        }
    });

    // 规则管理
    let rules_model = Rc::new(VecModel::default());
    ui.set_rules(rules_model.clone().into());

    load_rules_into_model(&rules_model);
    update_backend_rules(&proxy_server, &rules_model);

    let proxy_server_clone = proxy_server.clone();
    let rules_model_clone = rules_model.clone();
    ui.on_add_rule(move |domain, target, protocol| {
        let id = uuid::Uuid::new_v4().to_string();
        let rule = ProxyRule {
            id: SharedString::from(&id),
            domain,
            target,
            protocol,
            enabled: true,
        };
        rules_model_clone.push(rule);

        update_backend_rules(&proxy_server_clone, &rules_model_clone);
        persist_rules(&rules_model_clone);
    });

    let proxy_server_clone = proxy_server.clone();
    let rules_model_clone = rules_model.clone();
    ui.on_update_rule(move |id, domain, target, protocol| {
        let mut index_to_update = None;
        let mut enabled = true;

        for (i, rule) in rules_model_clone.iter().enumerate() {
            if rule.id == id {
                index_to_update = Some(i);
                enabled = rule.enabled;
                break;
            }
        }

        if let Some(i) = index_to_update {
            rules_model_clone.remove(i);
            rules_model_clone.insert(
                i,
                ProxyRule {
                    id,
                    domain,
                    target,
                    protocol,
                    enabled,
                },
            );

            update_backend_rules(&proxy_server_clone, &rules_model_clone);
            persist_rules(&rules_model_clone);
        }
    });

    let proxy_server_clone = proxy_server.clone();
    let rules_model_clone = rules_model.clone();
    ui.on_remove_rule(move |id| {
        let mut index_to_remove = None;
        for (i, rule) in rules_model_clone.iter().enumerate() {
            if rule.id == id {
                index_to_remove = Some(i);
                break;
            }
        }
        if let Some(i) = index_to_remove {
            rules_model_clone.remove(i);
            update_backend_rules(&proxy_server_clone, &rules_model_clone);
            persist_rules(&rules_model_clone);
        }
    });

    // 证书管理
    let ca = Arc::new(CertificateAuthority::new());
    let certs_model = Rc::new(VecModel::default());
    ui.set_certificates(certs_model.clone().into());

    // Load existing CA if available
    if let Some(info) = ca.load_ca_info() {
        certs_model.push(CertInfo {
            id: SharedString::from(&info.id),
            domain: SharedString::from(&info.domain),
            r#type: SharedString::from(&info.type_),
            issuer: SharedString::from(&info.issuer),
            validity: SharedString::from(&info.validity),
        });
    }

    let ca_clone = ca.clone();
    let certs_model_clone = certs_model.clone();
    ui.on_generate_ca(move || {
        match ca_clone.generate_ca_cert() {
            Ok(info) => {
                replace_ca_info(&certs_model_clone, info);
                println!("CA Certificate generated successfully");
            }
            Err(e) => eprintln!("Failed to generate CA: {}", e),
        }
    });

    let ca_clone = ca.clone();
    ui.on_open_cert_dir(move || {
        let path = ca_clone.get_cert_dir();
        #[cfg(target_os = "windows")]
        {
            let _ = std::process::Command::new("explorer")
                .arg(path)
                .spawn();
        }
        #[cfg(target_os = "macos")]
        {
            let _ = std::process::Command::new("open")
                .arg(path)
                .spawn();
        }
        #[cfg(target_os = "linux")]
        {
            let _ = std::process::Command::new("xdg-open")
                .arg(path)
                .spawn();
        }
    });

    let certs_model_clone = certs_model.clone();
    ui.on_delete_cert(move |id| {
        let mut index_to_remove = None;
        for (i, cert) in certs_model_clone.iter().enumerate() {
            if cert.id == id {
                index_to_remove = Some(i);
                break;
            }
        }
        if let Some(i) = index_to_remove {
            certs_model_clone.remove(i);
        }
    });

    let ca_clone = ca.clone();
    ui.on_export_cert(move |_id| {
        let cert_path = ca_clone.get_cert_dir().join("ca.crt");
        if !cert_path.exists() {
            eprintln!("Certificate file not found: {:?}", cert_path);
            return;
        }

        let task = rfd::AsyncFileDialog::new()
            .set_title("Export CA Certificate")
            .set_file_name("Ovo_CA.crt")
            .add_filter("Certificate", &["crt", "pem"])
            .save_file();

        let cert_path = cert_path.clone();
        tokio::spawn(async move {
            if let Some(file) = task.await {
                match std::fs::copy(&cert_path, file.path()) {
                    Ok(_) => println!("Certificate exported to: {:?}", file.path()),
                    Err(e) => eprintln!("Failed to export certificate: {}", e),
                }
            }
        });
    });

    // 切换代理
    // 错误处理
    // Hosts
    let hosts_model = Rc::new(VecModel::default());
    ui.set_hosts(hosts_model.clone().into());

    if let Err(e) = load_hosts_entries(&hosts_model) {
        eprintln!("Failed to load hosts file: {}", e);
    }

    let hosts_model_clone = hosts_model.clone();
    ui.on_refresh_hosts(move || {
        if let Err(e) = load_hosts_entries(&hosts_model_clone) {
            eprintln!("Failed to refresh hosts file: {}", e);
        }
    });

    // API 测试器
    let api_history_model = Rc::new(VecModel::default());
    ui.set_api_history(api_history_model.clone().into());

    // 发送 API 请求
    ui.on_api_send_request({
        let ui_handle = ui.as_weak();
        move |method: SharedString, url: SharedString, headers: SharedString, body: SharedString| {
            let ui_handle = ui_handle.clone();

            if let Some(ui) = ui_handle.upgrade() {
                ui.set_api_is_loading(true);
                ui.set_api_response_body(SharedString::default());
                ui.set_api_response_headers(SharedString::default());
                ui.set_api_response_markdown(StyledText::default());
                ui.set_api_response_status(0);
            }

            let method_str = method.to_string();
            let url_str = url.to_string();
            let headers_str = headers.to_string();
            let body_str = body.to_string();

            tokio::spawn(async move {
                let result = send_http_request(&method_str, &url_str, &headers_str, &body_str).await;
                let method_str2 = method_str.clone();
                let url_str2 = url_str.clone();

                let _ = slint::invoke_from_event_loop(move || {
                    if let Some(ui) = ui_handle.upgrade() {
                        ui.set_api_is_loading(false);
                        match result {
                            Ok((status, resp_headers, resp_body)) => {
                                ui.set_api_response_status(status as i32);
                                ui.set_api_response_body(SharedString::from(&resp_body));
                                ui.set_api_response_headers(SharedString::from(&resp_headers));
                                ui.set_api_response_markdown(response_markdown(&resp_body));

                                let now = time::OffsetDateTime::now_utc();
                                let timestamp = format!("{:02}:{:02}:{:02}", now.hour(), now.minute(), now.second());

                                let history_model = ui.get_api_history();
                                if let Some(vec_model) = history_model.as_any().downcast_ref::<VecModel<ApiHistoryItem>>() {
                                    vec_model.insert(0, ApiHistoryItem {
                                        id: SharedString::from(uuid::Uuid::new_v4().to_string()),
                                        method: SharedString::from(&method_str2),
                                        url: SharedString::from(&url_str2),
                                        timestamp: SharedString::from(&timestamp),
                                        status_code: status as i32,
                                    });
                                    if vec_model.row_count() > MAX_API_HISTORY_ENTRIES {
                                        vec_model.remove(MAX_API_HISTORY_ENTRIES);
                                    }
                                }
                            }
                            Err(e) => {
                                let message = format!("请求失败: {}", e);
                                ui.set_api_response_status(0);
                                ui.set_api_response_body(SharedString::from(&message));
                                ui.set_api_response_markdown(response_markdown(&message));
                            }
                        }
                    }
                });
            });
        }
    });

    // 清空历史记录
    let api_history_clone = api_history_model.clone();
    ui.on_api_clear_history(move || {
        while api_history_clone.row_count() > 0 {
            api_history_clone.remove(0);
        }
    });

    // 选择历史记录
    ui.on_api_select_history({
        let ui_handle = ui.as_weak();
        let api_history = api_history_model.clone();
        move |index: i32| {
            if let Some(item) = api_history.row_data(index as usize)
                && let Some(ui) = ui_handle.upgrade()
            {
                ui.set_api_response_body(SharedString::default());
                ui.set_api_response_headers(SharedString::default());
                ui.set_api_response_markdown(StyledText::default());
                ui.set_api_response_status(0);
                // Note: request-method and request-url are in-out properties on ApiTester,
                // but we can't set them directly from here since they're internal to the component.
                // The user will need to re-enter the URL or we'd need to expose them on AppWindow.
                // For now, just log the selection.
                println!("Selected history item: {} {}", item.method, item.url);
            }
        }
    });

    ui.on_show_error({
        let ui_handle = ui.as_weak();
        move |msg| {
            let ui = ui_handle.unwrap();
            ui.set_error_message(msg);
            ui.set_show_error_overlay(true);
        }
    });

    ui.on_close_error({
        let ui_handle = ui.as_weak();
        move || {
            let ui = ui_handle.unwrap();
            ui.set_show_error_overlay(false);
            ui.set_is_permission_error(false);
        }
    });

    // 以管理员身份重启
    ui.on_retry_as_admin(move || {
        if let Ok(exe_path) = std::env::current_exe() {
            println!("Relaunching as admin: {:?}", exe_path);
            
            #[cfg(target_os = "macos")]
            {
                let path = exe_path.to_string_lossy();
                let escaped_path = path.replace("'", "'\\''");
                let script = format!("do shell script \"'{}'\" with administrator privileges", escaped_path);
                
                let _ = std::process::Command::new("osascript")
                    .arg("-e")
                    .arg(script)
                    .spawn();
            }
            
            // Exit current instance
            std::process::exit(0);
        }
    });

    // 切换代理
    ui.on_toggle_proxy({
        let proxy_server = proxy_server.clone();
        let proxy_running = proxy_running.clone();
        let ui_handle = ui.as_weak();
        let ca = ca.clone();
        let certs_model = certs_model.clone();
        
        move |enable: bool| {
            let mut running = proxy_running.lock().unwrap();
            
            if enable && !*running {
                let server = proxy_server.clone();
                let ui = ui_handle.unwrap();
                let ui_handle_clone = ui_handle.clone();
                
                // Read configuration from UI
                let http_port = ui.get_http_port().parse::<u16>().unwrap_or(80);
                let https_port = ui.get_https_port().parse::<u16>().unwrap_or(443);
                let settings = ProxySettings {
                    cors_enabled: ui.get_cors_enabled(),
                    https_enabled: ui.get_https_enabled(),
                    auto_generate_certificates: ui.get_auto_generate_certificates(),
                };

                server.update_config(settings.proxy_config());
                persist_proxy_settings(settings);

                let ca_exists = ca.load_ca_info().is_some();
                if should_prepare_ca(settings, ca_exists) {
                    match ca.generate_ca_cert() {
                        Ok(info) => replace_ca_info(&certs_model, info),
                        Err(error) => {
                            ui.set_is_permission_error(false);
                            ui.invoke_show_error(SharedString::from(format!(
                                "启动代理前生成自签名证书失败: {}",
                                error
                            )));
                            ui.set_proxy_running(false);
                            return;
                        }
                    }
                }

                let ports = proxy_ports(http_port, https_port, settings.https_enabled);
                let started_ports = ports.clone();
                let proxy_running_on_error = proxy_running.clone();
                
                *running = true;
                tokio::spawn(async move {
                    if let Err(e) = server.start(ports).await {
                        eprintln!("Proxy server error: {}", e);

                        if let Ok(mut running) = proxy_running_on_error.lock() {
                            *running = false;
                        }
                        
                        // Check if it's a permission error
                        let is_permission_error = if let Some(io_err) = e.downcast_ref::<std::io::Error>() {
                            io_err.kind() == std::io::ErrorKind::PermissionDenied
                        } else {
                            false
                        };

                        let error_msg = format!("启动代理服务器失败: {}", e);
                        let _ = slint::invoke_from_event_loop(move || {
                            if let Some(ui) = ui_handle_clone.upgrade() {
                                ui.invoke_show_error(SharedString::from(error_msg));
                                ui.set_is_permission_error(is_permission_error);
                                ui.set_proxy_running(false);
                            }
                        });
                    }
                });
                println!("Proxy started on ports {:?}", started_ports);
            } else if !enable && *running {
                proxy_server.stop();
                *running = false;
                println!("Proxy stopped");
            }
            
            // Update UI state
            if let Some(ui) = ui_handle.upgrade() {
                ui.set_proxy_running(*running);
            }
        }
    });

    ui.run()?;

    Ok(())
}

fn proxy_ports(http_port: u16, https_port: u16, https_enabled: bool) -> Vec<u16> {
    let mut ports = vec![http_port];
    if https_enabled {
        ports.push(https_port);
    }
    ports.sort_unstable();
    ports.dedup();
    ports
}

fn should_prepare_ca(settings: ProxySettings, ca_exists: bool) -> bool {
    settings.https_enabled && settings.auto_generate_certificates && !ca_exists
}

fn replace_ca_info(model: &Rc<VecModel<CertInfo>>, info: CaInfo) {
    while model.row_count() > 0 {
        model.remove(0);
    }

    model.push(CertInfo {
        id: SharedString::from(info.id),
        domain: SharedString::from(info.domain),
        r#type: SharedString::from(info.type_),
        issuer: SharedString::from(info.issuer),
        validity: SharedString::from(info.validity),
    });
}

fn update_backend_rules(server: &Arc<ProxyServer>, model: &Rc<VecModel<ProxyRule>>) {
    let mut rules = Vec::new();
    for rule in model.iter() {
        rules.push(Rule {
            id: rule.id.to_string(),
            domain: rule.domain.to_string(),
            target: rule.target.to_string(),
            protocol: rule.protocol.to_string(),
            enabled: rule.enabled,
        });
    }
    server.update_rules(rules);
}

fn app_data_dir() -> PathBuf {
    if let Some(mut dir) = dirs::config_dir() {
        dir.push("ovo");
        return dir;
    }

    if let Some(mut dir) = dirs::home_dir() {
        dir.push(".ovo");
        return dir;
    }

    PathBuf::from(".")
}

fn rules_store_path() -> PathBuf {
    app_data_dir().join("rules.json")
}

fn proxy_settings_path() -> PathBuf {
    app_data_dir().join("proxy-settings.json")
}

fn load_proxy_settings() -> ProxySettings {
    let path = proxy_settings_path();
    if !path.exists() {
        return ProxySettings::default();
    }

    match fs::read_to_string(&path) {
        Ok(content) => match serde_json::from_str::<ProxySettings>(&content) {
            Ok(settings) => settings,
            Err(error) => {
                eprintln!("Failed to parse proxy settings {:?}: {}", path, error);
                ProxySettings::default()
            }
        },
        Err(error) => {
            eprintln!("Failed to read proxy settings {:?}: {}", path, error);
            ProxySettings::default()
        }
    }
}

fn persist_proxy_settings(settings: ProxySettings) {
    let path = proxy_settings_path();
    if let Some(dir) = path.parent()
        && let Err(error) = fs::create_dir_all(dir)
    {
        eprintln!("Failed to create proxy settings directory {:?}: {}", dir, error);
        return;
    }

    match serde_json::to_string_pretty(&settings) {
        Ok(content) => {
            if let Err(error) = fs::write(&path, content) {
                eprintln!("Failed to write proxy settings {:?}: {}", path, error);
            }
        }
        Err(error) => eprintln!("Failed to serialize proxy settings: {}", error),
    }
}

fn load_rules_store() -> RuleStore {
    let path = rules_store_path();
    if !path.exists() {
        return RuleStore::default();
    }

    match fs::read_to_string(&path) {
        Ok(content) => match serde_json::from_str::<RuleStore>(&content) {
            Ok(store) => store,
            Err(err) => {
                eprintln!("Failed to parse rules store {:?}: {}", path, err);
                RuleStore::default()
            }
        },
        Err(err) => {
            eprintln!("Failed to read rules store {:?}: {}", path, err);
            RuleStore::default()
        }
    }
}

fn load_rules_into_model(model: &Rc<VecModel<ProxyRule>>) {
    let store = load_rules_store();

    while model.row_count() > 0 {
        model.remove(0);
    }

    for rule in store.rules {
        model.push(ProxyRule {
            id: SharedString::from(rule.id),
            domain: SharedString::from(rule.domain),
            target: SharedString::from(rule.target),
            protocol: SharedString::from(rule.protocol),
            enabled: rule.enabled,
        });
    }
}

fn persist_rules(model: &Rc<VecModel<ProxyRule>>) {
    let mut rules = Vec::new();
    for rule in model.iter() {
        rules.push(PersistedRule {
            id: rule.id.to_string(),
            domain: rule.domain.to_string(),
            target: rule.target.to_string(),
            protocol: rule.protocol.to_string(),
            enabled: rule.enabled,
        });
    }

    let store = RuleStore { rules };
    let path = rules_store_path();

    if let Some(dir) = path.parent()
        && let Err(err) = fs::create_dir_all(dir)
    {
        eprintln!("Failed to create rules directory {:?}: {}", dir, err);
        return;
    }

    match serde_json::to_string_pretty(&store) {
        Ok(content) => {
            if let Err(err) = fs::write(&path, content) {
                eprintln!("Failed to write rules store {:?}: {}", path, err);
            }
        }
        Err(err) => {
            eprintln!("Failed to serialize rules store {:?}: {}", path, err);
        }
    }
}

fn is_valid_port(target: &str) -> bool {
    if target.is_empty() {
        return false;
    }

    match target.parse::<u16>() {
        Ok(port) => port != 0,
        Err(_) => false,
    }
}

fn hosts_file_path() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "C:\\Windows\\System32\\drivers\\etc\\hosts"
    }

    #[cfg(not(target_os = "windows"))]
    {
        "/etc/hosts"
    }
}

fn load_hosts_entries(model: &Rc<VecModel<HostEntry>>) -> Result<(), Box<dyn Error>> {
    let path = hosts_file_path();
    let content = fs::read_to_string(Path::new(path))?;

    while model.row_count() > 0 {
        model.remove(0);
    }

    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }

        let without_comment = trimmed.split('#').next().unwrap_or("").trim();
        if without_comment.is_empty() {
            continue;
        }

        let mut segments = without_comment.split_whitespace();
        let address = match segments.next() {
            Some(addr) => addr,
            None => continue,
        };

        let hostnames: Vec<&str> = segments.collect();
        if hostnames.is_empty() {
            continue;
        }

        model.push(HostEntry {
            address: SharedString::from(address),
            hostnames: SharedString::from(hostnames.join(" ")),
        });
    }

    Ok(())
}

async fn send_http_request(
    method: &str,
    url: &str,
    headers_json: &str,
    body: &str,
) -> Result<(u16, String, String), Box<dyn std::error::Error + Send + Sync>> {
    let client = reqwest::Client::new();

    let req_method = match method {
        "GET" => reqwest::Method::GET,
        "POST" => reqwest::Method::POST,
        "PUT" => reqwest::Method::PUT,
        "DELETE" => reqwest::Method::DELETE,
        "PATCH" => reqwest::Method::PATCH,
        _ => reqwest::Method::GET,
    };

    let mut builder = client.request(req_method.clone(), url);

    // Parse and apply custom headers
    if !headers_json.trim().is_empty()
        && let Ok(map) = serde_json::from_str::<serde_json::Map<String, serde_json::Value>>(headers_json)
    {
        for (key, value) in map {
            if let Some(v) = value.as_str() {
                builder = builder.header(&key, v);
            }
        }
    }

    // Add body for non-GET methods
    if req_method != reqwest::Method::GET && !body.is_empty() {
        builder = builder.body(body.to_string());
    }

    let response = builder.send().await?;
    let status = response.status().as_u16();

    // Collect response headers
    let mut header_lines = Vec::new();
    for (name, value) in response.headers() {
        if let Ok(v) = value.to_str() {
            header_lines.push(format!("{}: {}", name, v));
        }
    }
    let resp_headers = header_lines.join("\n");

    let resp_body = response.text().await?;

    Ok((status, resp_headers, resp_body))
}

fn response_markdown(body: &str) -> StyledText {
    StyledText::from_markdown(body).unwrap_or_else(|error| {
        eprintln!("Failed to render response as Markdown: {error}");
        StyledText::from_plain_text(body)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn response_markdown_renders_supported_markup() {
        let body = "**成功**：请求已完成";

        assert_eq!(response_markdown(body), StyledText::from_markdown(body).unwrap());
    }

    #[test]
    fn response_markdown_falls_back_to_plain_text_for_unsupported_markup() {
        let body = "# 暂不支持的标题";

        assert_eq!(response_markdown(body), StyledText::from_plain_text(body));
    }

    #[test]
    fn proxy_settings_round_trip_all_three_switches() {
        let settings = ProxySettings {
            cors_enabled: false,
            https_enabled: true,
            auto_generate_certificates: false,
        };

        let json = serde_json::to_string(&settings).unwrap();
        assert_eq!(serde_json::from_str::<ProxySettings>(&json).unwrap(), settings);
        assert_eq!(
            serde_json::from_str::<ProxySettings>("{}").unwrap(),
            ProxySettings::default()
        );
    }

    #[test]
    fn proxy_ports_follow_the_https_switch() {
        assert_eq!(proxy_ports(8080, 8443, false), vec![8080]);
        assert_eq!(proxy_ports(8080, 8443, true), vec![8080, 8443]);
        assert_eq!(proxy_ports(8080, 8080, true), vec![8080]);
    }

    #[test]
    fn automatic_certificate_preparation_requires_https_and_a_missing_ca() {
        let enabled = ProxySettings::default();
        assert!(should_prepare_ca(enabled, false));
        assert!(!should_prepare_ca(enabled, true));

        let without_https = ProxySettings {
            https_enabled: false,
            ..enabled
        };
        assert!(!should_prepare_ca(without_https, false));

        let without_automatic_generation = ProxySettings {
            auto_generate_certificates: false,
            ..enabled
        };
        assert!(!should_prepare_ca(without_automatic_generation, false));
    }
}
