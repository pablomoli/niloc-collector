# NilocCollector

iOS app for collecting indoor trajectory data compatible with the [NILoc](https://github.com/pablomoli/niloc) neural indoor localization framework.

## Overview

NilocCollector uses ARKit's LiDAR-based world tracking to capture centimeter-accurate indoor trajectories, aligns them to a floorplan image via user-placed calibration anchors, and exports data in the exact format NILoc expects for training.

### Key Features

- **ARKit 6-DoF Tracking**: Uses LiDAR-equipped iPhones for ground-truth positioning
- **Floorplan Calibration**: Tap-to-mark correspondence points between physical locations and floorplan pixels
- **10 Hz Pose Sampling**: Consistent sampling rate matching NILoc's expected input frequency
- **100 Hz Raw IMU**: Archives CoreMotion data alongside each trajectory; exported as `{trajectory_id}_imu.csv` next to the pose `.txt` for downstream VIO drift simulation or RoNIN post-processing
- **One-Tap Export**: Generates train/val/test splits and YAML configs automatically

## Requirements

- **Device**: iPhone 12 Pro or later (LiDAR sensor required)
- **iOS**: 17.0+
- **Xcode**: 15.0+

## Building

1. Open `NilocCollector.xcodeproj` in Xcode
2. Select your physical device (simulator lacks ARKit/LiDAR support)
3. Update the signing team in project settings
4. Build and run (Cmd+R)

## Usage Workflow

### 1. Create a Building Project

1. Open the app and tap the **+** button
2. Enter a building name (e.g., "officeA")
3. The name becomes the export folder name in `data/{name}/`

### 2. Import and Calibrate Floorplan

1. Tap **Calibrate Floorplan**
2. Import a floorplan image from Photos or Files
   - Image should have walkable areas clearly visible
   - The red channel will be used for NILoc's walkability mask (red=walkable)
3. Place calibration anchors:
   - Tap a recognizable point on the floorplan (e.g., a corner, doorway)
   - Walk to that physical location
   - Tap **Mark Position**
   - Repeat for at least 3 points (more = better accuracy)
4. Check the residual error display -- under 10 pixels is good
5. Tap **Save**

### 3. Record Trajectories

1. Tap **Record Trajectory**
2. Wait for tracking state to show "Normal"
3. Tap **Start Recording**
4. Walk your desired path through the building
5. Tap **Stop & Save**
6. Repeat for multiple trajectories (aim for 10+ for training)

### 4. Export Data

1. Switch to the **Export** tab
2. Select the building to export
3. Tap **Export to Files**
4. Save to a location accessible from your Mac (e.g., iCloud Drive)

### 5. Use with NILoc

Copy the exported folder to your NILoc project:

```bash
# On Mac, after AirDrop or iCloud sync:
# Replace <niloc_path> with your local NILoc repository path
cp -r ~/Downloads/niloc_export_*/data/officeA <niloc_path>/data/

# Copy config files
cp ~/Downloads/niloc_export_*/config/grid_officeA.yaml <niloc_path>/niloc/config/grid/officeA.yaml
cp ~/Downloads/niloc_export_*/config/dataset_officeA.yaml <niloc_path>/niloc/config/dataset/officeA.yaml

# Generate walkability mask and train
cd <niloc_path>
./generate_masks.sh officeA
./train_imu.sh officeA
```

## Export Format

The app exports a directory structure matching NILoc's expectations:

```
niloc_export_{uuid}/
  data/{building_name}/
    floorplan.png                    # Original floorplan image
    s_20240115_143022.txt            # Trajectory file (one per recording)
    s_20240115_143022_imu.csv        # Raw 100 Hz IMU archive (same session)
    s_20240115_143512.txt
    s_20240115_143512_imu.csv
    ...
    train.txt                        # 70% of trajectories
    val.txt                          # 15% of trajectories
    test.txt                         # 15% of trajectories
  config/
    grid_{building_name}.yaml        # Grid configuration for NILoc
    dataset_{building_name}.yaml     # Dataset configuration for NILoc
```

### Trajectory File Format

Each `.txt` file contains space-separated columns at 10 Hz:

| Column | Description |
|--------|-------------|
| 1 | Timestamp (seconds from recording start) |
| 2 | VIO X position (floorplan pixels) |
| 3 | VIO Y position (floorplan pixels) |
| 4 | Ground-truth X position (floorplan pixels) |
| 5 | Ground-truth Y position (floorplan pixels) |

**Note**: In v1, columns 2-3 and 4-5 are identical (both from ARKit). A
future version will dead-reckon raw IMU for realistic VIO drift in
columns 2-3.

### Raw IMU Archive Format

Each `{trajectory_id}_imu.csv` file contains comma-separated columns at
100 Hz, captured from CoreMotion's `deviceMotion` stream in parallel
with the ARKit pose recording. The CSV has a header row followed by
data:

```
timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z
0.000000,0.012,-0.007,0.003,0.001,0.002,-0.000
0.010000,0.014,-0.006,0.004,0.002,0.001,-0.001
...
```

| Column | Description |
|--------|-------------|
| 1 | Timestamp (seconds from recording start) |
| 2–4 | User acceleration x/y/z (m/s², gravity removed) |
| 5–7 | Rotation rate x/y/z (rad/s) |

This is intentionally the raw device-frame signal — no gravity
re-introduced, no world-frame rotation applied, no orientation
integration. Downstream consumers are expected to apply their own
preprocessing (RoNIN, VINS, ARKit simulation, etc.) depending on what
VIO characteristics they want to model.

Note that timestamps in the `_imu.csv` are referenced to the IMU
recorder's start, not the ARKit recorder's. The two streams start
together in `RecordingView` but are independent CoreMotion/ARKit
callbacks, so their zero-points may differ by up to a few milliseconds.
Cross-stream alignment should match on wall-clock elapsed time rather
than absolute index.

## Architecture

See [ARCHITECTURE.md](ARCHITECTURE.md) for detailed design documentation.

```
NilocCollector/
  App/                    # SwiftUI app entry and navigation
  Models/                 # Data structures (transforms, sessions, projects)
  Recording/              # ARKit and CoreMotion capture
  Calibration/            # Floorplan alignment UI
  Tracking/               # Live recording view with map overlay
  Export/                 # NILoc format generation
  Persistence/            # File-based storage
  Utilities/              # simd extensions
```

## Calibration Tips

- **Use distinct landmarks**: Corners, doorways, and column edges work well
- **Spread anchors out**: Cover the full area you'll be recording in
- **Avoid colinear points**: Three points in a line can't determine rotation properly
- **Check residual error**: Under 5px is excellent, under 10px is good, over 20px suggests a bad anchor
- **More anchors help**: 5-6 well-placed anchors give robust results

## Troubleshooting

### "Tracking: Limited" or "Tracking: Not Available"

- Ensure adequate lighting
- Move slowly to help ARKit initialize
- Avoid featureless surfaces (plain walls, floors)

### High calibration residual error

- Delete and re-mark anchors that might be inaccurate
- Ensure you're standing exactly at the marked location when pressing "Mark"
- Use more anchors spread across the space

### Export fails with "No calibration"

- Complete the calibration step with at least 2 anchor points
- Save the calibration before recording

## License

This app is a companion to the NILoc project. See the [NILoc repository](https://github.com/pablomoli/niloc) for license details.
