#[cfg(feature = "dom")]
mod website {
    use day::prelude::*;

    day::day_start!(options: WindowOptions::default(), root);

    pub fn root() -> impl Piece {
        scroll(column((
            label("Sleep Bridge").font(Font::LargeTitle),
            label("Sleep stages from compatible Casio watches in Apple Health."),
            label("The iPhone app uses Bluetooth to read sleep intervals from your watch and writes them locally to Apple Health. No account, developer server, ads or tracking."),
            label("You can stop automatic imports in Shortcuts and revoke access in iOS Settings. To remove an imported record, use Apple Health."),
        )).spacing(Space::L).padding(Space::XL))
    }
}
