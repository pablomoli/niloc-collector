# NilocCollector Architecture

This document explains the design decisions and technical implementation of NilocCollector.

## Design Goals

1. **Zero external dependencies**: Uses only Apple frameworks (ARKit, CoreMotion, SwiftUI)
2. **Accurate ground truth**: LiDAR-based ARKit tracking provides cm-level indoor accuracy
3. **NILoc compatibility**: Exports match the exact format expected by the training pipeline
4. **Simple calibration**: Users can align floorplans without surveying equipment

## Coordinate Systems

Understanding the coordinate transformations is critical to this app:

```
ARKit World Frame              Floorplan Pixel Frame
(meters, Y-up)                 (pixels, origin top-left)
      Y                              +-------> X
      |                              |
      |                              |
      +-----> X                      v Y
     /
    Z

Floor plane = (X, Z)           Image plane = (X, Y)
```

### ARKit Coordinate System

- Right-handed, Y-up (gravity-aligned)
- Origin is where the AR session started
- Units are meters
- **Floor plane is (X, Z)**, not (X, Y) -- this is a common gotcha

### Floorplan Pixel Coordinates

- Origin at top-left corner of the image
- X increases rightward, Y increases downward
- Units are pixels
- In NILoc, each pixel is one grid cell (cell_length=1.0)

### The Affine Transform

The calibration process computes a 2D affine transform that maps:

```
ARKit (X, Z) in meters  -->  Floorplan (X, Y) in pixels
```

This handles:
- **Translation**: ARKit origin is arbitrary; floorplan origin is top-left
- **Rotation**: Phone orientation when AR started vs. floorplan north
- **Scale**: Meters to pixels conversion
- **Shear**: Corrects for non-square floorplan distortion (if any)

## Module Overview

### Models/

**AffineTransform2D.swift**
- 6-parameter affine transform: `[a, b, tx; c, d, ty]`
- Least-squares solver using normal equations for 3+ points
- Similarity transform (4 DOF) fallback for exactly 2 points
- Uses Gaussian elimination instead of deprecated CLAPACK APIs

**AnchorPoint.swift**
- Stores one calibration correspondence
- `worldPosition`: ARKit (X, Z) in meters
- `pixelPosition`: Floorplan (X, Y) in pixels

**BuildingProject.swift**
- Container for all building-related data
- Holds calibration anchors and computed transform
- Tracks associated recording session IDs

**RecordingSession.swift**
- One trajectory recording
- Contains array of timestamped pose samples
- Generates filename from start timestamp

**GridConfig.swift**
- NILoc grid configuration
- Produces YAML output for `niloc/config/grid/`

### Recording/

**ARSessionManager.swift**
- Manages `ARWorldTrackingConfiguration` with LiDAR scene reconstruction
- 10 Hz pose sampling via `Timer` (not frame callback -- ensures consistent rate)
- Extracts floor-plane position from `camera.transform.columns.3`

Why timer-based sampling instead of `session(_:didUpdate:)`?
- ARKit frame rate varies (30-60 Hz depending on conditions)
- NILoc expects consistent 10 Hz data
- Timer ensures exactly 10 samples/second regardless of render rate

**IMURecorder.swift**
- CoreMotion `deviceMotionUpdates` at 100 Hz
- Records to separate queue to avoid blocking main thread
- Exports as CSV for future dead-reckoning pipeline

### Calibration/

**CalibrationViewModel.swift**
- Manages anchor list and pending tap point
- Recomputes affine transform on each anchor change
- Calculates residual error for quality feedback

**CalibrationView.swift**
- Zoomable floorplan display with gesture handling
- Converts tap coordinates to image pixel coordinates
- Renders anchor markers and pending point indicator

### Tracking/

**RecordingView.swift**
- Shows live position on floorplan during recording
- Displays tracking state and sample count
- Coordinates ARSessionManager and IMURecorder start/stop

**FloorplanOverlayView.swift**
- Draws recorded path as polyline
- Shows current position as animated dot
- Scales floorplan to fit screen while preserving aspect ratio

### Export/

**ExportManager.swift**
- Transforms all session poses through affine to pixel coordinates
- Writes 5-column trajectory files
- Generates 70/15/15 train/val/test splits
- Creates grid and dataset YAML configs

### Persistence/

**ProjectStore.swift**
- File-based persistence in `Documents/buildings/{name}/`
- JSON encoding for project metadata
- Separate files per session for incremental saves

Directory layout:
```
Documents/
  buildings/
    officeA/
      project.json          # BuildingProject
      floorplan.png
      sessions/
        {uuid}_poses.json   # RecordingSession
        {uuid}_imu.csv      # Raw IMU archive
```

## Data Flow

```
┌─────────────────┐
│  ARKit Session  │──────────────────────────────────────┐
│  (60 Hz poses)  │                                      │
└────────┬────────┘                                      │
         │ Timer samples at 10 Hz                        │
         ▼                                               │
┌─────────────────┐    ┌─────────────────┐              │
│  PoseSample[]   │    │ IMURecorder     │              │
│  (timestamp +   │    │ (100 Hz CSV)    │              │
│   4x4 matrix)   │    └────────┬────────┘              │
└────────┬────────┘             │                       │
         │                      │ Archived for v2       │
         │                      ▼                       │
         │             ┌─────────────────┐              │
         │             │ sessions/{id}_  │              │
         │             │ imu.csv         │              │
         │             └─────────────────┘              │
         ▼                                              │
┌─────────────────┐                                     │
│ RecordingSession│                                     │
│ (saved to JSON) │                                     │
└────────┬────────┘                                     │
         │                                              │
         │ On Export                                    │
         ▼                                              │
┌─────────────────┐    ┌─────────────────┐             │
│ AffineTransform │◄───│ Anchor Points   │◄────────────┘
│ (from calib)    │    │ (user-marked)   │   User taps floorplan
└────────┬────────┘    └─────────────────┘   + marks position
         │
         │ transform.apply(pose.floorPosition)
         ▼
┌─────────────────┐
│ Pixel coords    │
│ (floorplan)     │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ .txt trajectory │──► NILoc training
│ ts vio_x vio_y  │
│    gt_x  gt_y   │
└─────────────────┘
```

## Why These Choices?

### Timer-based sampling vs. frame callback

ARKit's frame rate fluctuates based on scene complexity and thermal state. A `Timer` at 0.1s intervals guarantees consistent 10 Hz sampling that NILoc expects, regardless of whether ARKit is running at 30, 45, or 60 FPS.

### Affine transform vs. homography

A 2D affine transform (6 DOF) is sufficient because:
- Both coordinate systems are planar (floor plane and image plane)
- No perspective projection is involved (we're not mapping camera images)
- Affine handles scale, rotation, translation, and shear
- Simpler to solve and more numerically stable than a homography

### Manual Gaussian elimination vs. LAPACK

The old CLAPACK interface (`dgesv_`, `__CLPK_integer`) was deprecated in iOS 16.4. Options were:
1. Add `-DACCELERATE_NEW_LAPACK` compiler flag and use new API
2. Implement our own solver

We chose option 2 because:
- The system is always 3x3 (trivial size)
- Zero framework dependencies for this math
- Gaussian elimination with partial pivoting is robust for small systems
- Avoids compiler flag configuration complexity

### File-based persistence vs. Core Data

- Simple JSON files are human-readable and debuggable
- No schema migrations needed
- Easy to inspect/modify with text editors
- Project data is small (KB per session, not MB)
- Core Data would be overkill for this use case

### VIO == GT in v1

Currently, both VIO (columns 2-3) and GT (columns 4-5) contain identical ARKit poses. This is valid because:
- ARKit with LiDAR is accurate enough to serve as both
- NILoc's training loop handles this case
- A v2 can dead-reckon the archived IMU CSV for realistic VIO drift

## Future Improvements

1. **IMU dead-reckoning**: Process the 100 Hz IMU CSV to generate drifted VIO for columns 2-3
2. **Multi-floor support**: Add floor selection and per-floor calibration
3. **Anchor refinement**: Allow dragging anchors to fine-tune position
4. **Session preview**: Show trajectory on map before export
5. **Batch recording**: Queue multiple trajectories without returning to menu
