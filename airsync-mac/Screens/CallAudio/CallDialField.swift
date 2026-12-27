//
//  CallDialField.swift
//  airsync-mac
//
//  Fork: a number to call through the phone.
//

import SwiftUI

struct CallDialField: View {
    @Binding var number: String
    let error: String?
    var call: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Phone number", text: $number)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(call)
                Button(action: call) { Label("Call", systemImage: "phone.fill") }
                    .disabled(number.isEmpty)
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
