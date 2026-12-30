#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod app;
mod core;
mod jobs;
mod keys;
mod paste;
mod platform;
mod settings;
#[cfg(feature = "shots")]
mod shots;
mod ui;

use eframe::egui;

fn main() -> eframe::Result {
    // 把文件拖到程序图标上，或在「打开方式」里选本程序，路径会从这里进来。
    let paths: Vec<std::path::PathBuf> = std::env::args_os()
        .skip(1)
        .map(std::path::PathBuf::from)
        .filter_map(|p| std::path::absolute(p).ok())
        .collect();

    let mut viewport = egui::ViewportBuilder::default()
        .with_title("QENC")
        .with_app_id("qenc")
        .with_inner_size(ui::WINDOW)
        .with_resizable(false)
        .with_maximize_button(false)
        .with_decorations(false);
    if let Ok(icon) = eframe::icon_data::from_png_bytes(include_bytes!("../assets/icon.png")) {
        viewport = viewport.with_icon(icon);
    }
    #[allow(unused_mut)]
    let mut options = eframe::NativeOptions {
        viewport,
        centered: true,
        ..Default::default()
    };
    #[cfg(windows)]
    if let eframe::egui_wgpu::WgpuSetup::CreateNew(setup) = &mut options.wgpu_options.wgpu_setup {
        // 画几个按钮用不着独立显卡，省电。
        setup.power_preference = wgpu::PowerPreference::LowPower;
    }
    let result = eframe::run_native(
        "QENC",
        options,
        Box::new(|cc| {
            #[cfg(windows)]
            platform::style_window(cc);
            Ok(Box::new(app::App::new(cc, paths)))
        }),
    );
    if let Err(e) = &result {
        rfd::MessageDialog::new()
            .set_title("QENC 打不开窗口")
            .set_description(format!("图形界面启动失败：{e}"))
            .show();
    }
    result
}
