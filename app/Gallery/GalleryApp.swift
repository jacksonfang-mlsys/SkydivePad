import SwiftUI

/// Test fixture: one screen with every common iPadOS control. Its whole state is published in one
/// accessibility element (identifier "state") so a test can check what an action really changed.
@main struct GalleryApp: App { var body: some Scene { WindowGroup { Gallery() } } }

struct Gallery: View {
    @State private var toggle = false
    @State private var slider = 20.0
    @State private var stepper = 3
    @State private var segment = "A"
    @State private var menu = "Red"
    @State private var wheel = 5
    @State private var text = ""
    @State private var secret = ""
    @State private var taps = 0
    @State private var date = Date(timeIntervalSince1970: 1_800_000_000)
    @State private var alert = false
    @State private var alertAnswer = "-"
    @State private var sheet = false
    @State private var sheetDone = false
    @State private var picked = "-"
    @State private var tab = 0
    @State private var search = ""
    @State private var submitted = "-"
    @State private var longPressed = false
    @State private var doubles = 0

    var state: String {
        "toggle=\(toggle ? 1 : 0);slider=\(Int(slider.rounded()));stepper=\(stepper);segment=\(segment);menu=\(menu);wheel=\(wheel);text=\(text);secret=\(secret);taps=\(taps);alert=\(alertAnswer);sheet=\(sheetDone ? 1 : 0);row=\(picked);tab=\(tab);search=\(search);submitted=\(submitted);long=\(longPressed ? 1 : 0);double=\(doubles);day=\(Calendar.current.component(.day, from: date))"
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                Form {
                    Section("Basics") {
                        Button("Tap me") { taps += 1 }
                        Toggle("Dark roast", isOn: $toggle)
                        HStack { Text("Volume"); Slider(value: $slider, in: 0...100).accessibilityLabel("Volume") }
                        Stepper("Cups \(stepper)", value: $stepper, in: 0...10)
                        Picker("Size", selection: $segment) { ForEach(["A", "B", "C"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                        Picker("Colour", selection: $menu) { ForEach(["Red", "Green", "Blue"], id: \.self) { Text($0) } }.pickerStyle(.menu)
                        Text("Double tap me").onTapGesture(count: 2) { doubles += 1 }.accessibilityAddTraits(.isButton)
                        Text("Hold me").onLongPressGesture { longPressed = true }.accessibilityAddTraits(.isButton)
                    }
                    Section("Text") {
                        TextField("Name", text: $text).onSubmit { submitted = text }
                        SecureField("Passcode", text: $secret)
                    }
                    Section("Wheel") {
                        Picker("Count", selection: $wheel) { ForEach(0..<60, id: \.self) { Text("\($0) items") } }.pickerStyle(.wheel).frame(height: 140)
                    }
                    Section("Date") { DatePicker("Day", selection: $date, displayedComponents: .date) }
                    Section("Dialogs") {
                        Button("Show alert") { alert = true }
                        Button("Show sheet") { sheet = true }
                    }
                    Section("Long list") { ForEach(1...40, id: \.self) { i in Button("Row \(i)") { picked = "\(i)" } } }
                }
                .safeAreaInset(edge: .bottom) { Text(state).font(.system(size: 11, design: .monospaced)).padding(6).frame(maxWidth: .infinity).background(.thinMaterial).accessibilityIdentifier("state") }
                .navigationTitle("Gallery")
                .searchable(text: $search)
                .alert("Delete the draft?", isPresented: $alert) {
                    Button("Delete", role: .destructive) { alertAnswer = "delete" }
                    Button("Keep", role: .cancel) { alertAnswer = "keep" }
                }
                .sheet(isPresented: $sheet) {
                    VStack(spacing: 20) { Text("Sheet"); Button("Confirm") { sheetDone = true; sheet = false }; Button("Close") { sheet = false } }.padding(40)
                }
            }
            .tabItem { Label("Controls", systemImage: "slider.horizontal.3") }.tag(0)
            Button("Second tab button") { taps += 100 }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { Text(state).font(.system(size: 11, design: .monospaced)).padding(6).accessibilityIdentifier("state") }
                .tabItem { Label("Other", systemImage: "square") }.tag(1)
        }
    }
}
