import PencilKit
import PhotosUI
import SwiftUI

struct CameraPicker: UIViewControllerRepresentable {
  let selected: (UIImage) -> Void
  @Environment(\.dismiss) private var dismiss
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate
  {
    let parent: CameraPicker
    init(_ parent: CameraPicker) { self.parent = parent }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      if let photo = info[.originalImage] as? UIImage { parent.selected(photo) }
      parent.dismiss()
    }
  }
}

private func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  return UIGraphicsImageRenderer(size: size, format: format)
}

struct CropPlacement: Equatable, Codable {
  var zoom: CGFloat = 1
  var angle: Double = 0
  // Store translation as a fraction of the crop square on both axes.
  var offset = CGSize.zero

  func render(_ photo: UIImage) -> UIImage {
    let side: CGFloat = 1200
    let size = CGSize(width: side, height: side)
    return renderer(size).image { context in
      UIColor.black.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      let scale = side / max(photo.size.width, photo.size.height) * zoom
      let width = photo.size.width * scale
      let height = photo.size.height * scale
      let canvas = context.cgContext
      canvas.translateBy(
        x: side / 2 + offset.width * side, y: side / 2 + offset.height * side)
      canvas.rotate(by: angle * .pi / 180)
      photo.draw(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
    }
  }
}

struct CropStudio: View {
  let photo: UIImage
  @Binding var placement: CropPlacement
  let next: () -> Void
  @GestureState private var movement = CGSize.zero
  @GestureState private var pinch: CGFloat = 1
  @GestureState private var rotation: Angle = .zero

  var body: some View {
    GeometryReader { frame in
      let edge = max(1, min(frame.size.width, frame.size.height - 100))
      VStack(spacing: 0) {
        HStack(spacing: 22) {
          Label("Drag", systemImage: "move.3d")
          Label("Pinch", systemImage: "plus.magnifyingglass")
          Label("Rotate", systemImage: "rotate.right")
        }.font(.caption).padding(12).frame(maxWidth: .infinity).foregroundStyle(.white).background(
          Color(white: 0.14))
        Spacer()
        ZStack {
          Color.black
          Image(uiImage: photo).resizable().scaledToFit()
            .scaleEffect(placement.zoom * pinch)
            .rotationEffect(.degrees(placement.angle) + rotation)
            .offset(x: placement.offset.width * edge + movement.width, y: placement.offset.height * edge + movement.height)
        }.frame(width: edge, height: edge).clipped().contentShape(Rectangle())
          .overlay {
            Canvas { context, size in
              var grid = Path()
              for part in [1.0 / 3, 2.0 / 3] {
                let x = size.width * part, y = size.height * part
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
              }
              context.stroke(grid, with: .color(.white.opacity(0.55)), lineWidth: 0.6)
            }.allowsHitTesting(false)
          }
          .gesture(
            DragGesture().updating($movement) { value, state, _ in state = value.translation }
              .onEnded {
                placement.offset.width += $0.translation.width / edge
                placement.offset.height += $0.translation.height / edge
              }
          )
          .simultaneousGesture(
            MagnificationGesture().updating($pinch) { value, state, _ in state = value }
              .onEnded { placement.zoom = min(8, max(0.25, placement.zoom * $0)) }
          )
          .simultaneousGesture(
            RotationGesture().updating($rotation) { value, state, _ in state = value }
              .onEnded { placement.angle += $0.degrees }
          )
          .onTapGesture(count: 2) { placement = CropPlacement() }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Photo position")
          .accessibilityValue("Zoom \(Int(placement.zoom * 100))%, rotation \(Int(placement.angle))°, horizontal offset \(Int(placement.offset.width * 100))%, vertical offset \(Int(placement.offset.height * 100))%")
          .accessibilityIdentifier("crop.canvas")
        Spacer()
        HStack(spacing: 16) {
          Button {
            placement = CropPlacement()
          } label: {
            Label("Reset", systemImage: "arrow.counterclockwise")
          }
          Text("\(Int(placement.zoom * 100))%")
          Text("\(Int(placement.angle))°")
        }.font(.subheadline).padding(12).frame(maxWidth: .infinity).background(
          Color(white: 0.085)).foregroundStyle(.white)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) { Button("Next", action: next) }
        }
    }.background(Color(white: 0.085))
  }
}

// Use a fixed coordinate space so strokes stay registered across devices and layout changes.
struct InkStudio: View {
  let photo: UIImage
  @Binding var drawing: PKDrawing
  @State private var erasing = false
  @State private var color = Color.white
  @State private var width = 6.0
  @State private var canvas = PKCanvasView()
  private var size: CGSize { Self.size(for: photo) }

  static func size(for image: UIImage) -> CGSize {
    let scale = 320 / max(image.size.width, image.size.height)
    return CGSize(width: image.size.width * scale, height: image.size.height * scale)
  }
  static func payload(photo: UIImage, drawing: PKDrawing) throws -> [String: Any]? {
    guard !drawing.strokes.isEmpty else { return nil }
    let box = CGRect(origin: .zero, size: size(for: photo))
    let scale: CGFloat = 3
    let output = renderer(CGSize(width: box.width * scale, height: box.height * scale)).image {
      ctx in
      ctx.cgContext.scaleBy(x: scale, y: scale)
      photo.draw(in: box)
      drawing.image(from: box, scale: scale).draw(in: box)
    }
    guard let bytes = output.jpegData(compressionQuality: 0.85) else {
      throw ServiceError(message: "Couldn’t export drawing.")
    }
    return ["dataUrl": "data:image/jpeg;base64," + bytes.base64EncodedString()]
  }

  var body: some View {
    VStack(spacing: 0) {
      GeometryReader { proxy in
        let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
        ZStack {
          Image(uiImage: photo).resizable()
          InkCanvas(
            canvas: canvas, drawing: $drawing, color: UIColor(color), width: width, erasing: erasing
          )
        }.frame(width: size.width, height: size.height).scaleEffect(scale)
          .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
        Color(white: 0.085))
      HStack(spacing: 2) {
        tool("Pen", "pencil.tip", selected: !erasing) { erasing = false }
        tool("Eraser", "eraser", selected: erasing) { erasing = true }
        Spacer(minLength: 2)
        tool("Thinner brush", "minus") { width = max(1, width - 4) }
        Text("\(Int(width))px").monospacedDigit().font(.caption.weight(.medium))
        tool("Thicker brush", "plus") { width = min(50, width + 4) }
        Spacer(minLength: 2)
        ColorPicker("Ink", selection: $color, supportsOpacity: false).labelsHidden()
          .onChange(of: color) { _, _ in erasing = false }
        tool("Undo", "arrow.uturn.backward") { canvas.undoManager?.undo() }
        tool("Redo", "arrow.uturn.forward") { canvas.undoManager?.redo() }
      }.padding(.horizontal, 6).padding(.vertical, 6)
        .foregroundStyle(.white).background(Color(white: 0.085)).overlay(alignment: .top) { Divider() }
    }
  }

  private func tool(_ label: String, _ icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 17, weight: .medium))
        .foregroundStyle(Color.white)
        .frame(width: 34, height: 34)
        .background(selected ? Color(white: 0.25) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .frame(minHeight: 44)
    }.buttonStyle(.plain).accessibilityLabel(label)
  }

}

private struct InkCanvas: UIViewRepresentable {
  let canvas: PKCanvasView
  @Binding var drawing: PKDrawing
  let color: UIColor
  let width: CGFloat
  let erasing: Bool
  class Coordinator: NSObject, PKCanvasViewDelegate {
    var binding: Binding<PKDrawing>
    init(_ binding: Binding<PKDrawing>) { self.binding = binding }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
      binding.wrappedValue = canvasView.drawing
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator($drawing) }
  func makeUIView(context: Context) -> PKCanvasView {
    canvas.backgroundColor = .clear
    canvas.isOpaque = false
    canvas.isScrollEnabled = false
    canvas.drawingPolicy = .anyInput
    canvas.overrideUserInterfaceStyle = .light
    canvas.drawing = drawing
    canvas.delegate = context.coordinator
    return canvas
  }
  func updateUIView(_ view: PKCanvasView, context: Context) {
    view.tool = erasing ? PKEraserTool(.vector) : PKInkingTool(.pen, color: color, width: width)
  }
}
