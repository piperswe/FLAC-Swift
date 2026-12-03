// Option syntax shared by the flac and metaflac front ends. See COPYING.GPL.
import FLAC

public struct CommandOption: Sendable {
  public let name: String
  public let argument: String?

  public func value() throws -> String {
    guard let argument else { throw FLACError.invalid("missing value for " + name) }
    return argument
  }
}

public struct CommandOptions: Sendable {
  private let names: Set<String>
  private let required: Set<String>
  private let optional: Set<String>
  private let shortNames: [Character: String]

  public init(
    flags: [String], required: Set<String>, optional: Set<String> = [],
    shortNames: [Character: String]
  ) {
    names = Set(flags).union(required).union(optional)
    self.required = required
    self.optional = optional
    self.shortNames = shortNames
  }

  public func parse(_ arguments: [String]) throws -> (options: [CommandOption], files: [String]) {
    var options: [CommandOption] = []
    var files: [String] = []
    var args = arguments[...]
    func append(_ name: String, attached: Substring?) throws {
      var value = attached.map(String.init)
      if required.contains(name) && value == nil {
        guard let next = args.popFirst() else {
          throw FLACError.invalid("missing value for " + name)
        }
        value = next
      } else if value != nil && !required.contains(name) && !optional.contains(name) {
        throw FLACError.invalid("unexpected value for " + name)
      }
      options.append(CommandOption(name: name, argument: value))
    }
    while let token = args.popFirst() {
      if token == "--" {
        files.append(contentsOf: args)
        break
      }
      if token.hasPrefix("--") {
        let fields = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        var name = String(fields[0])
        if !names.contains(name) {
          let matches = names.filter { $0.hasPrefix(name) }
          guard matches.count == 1, let match = matches.first else { throw FLACError.invalid(name) }
          name = match
        }
        try append(name, attached: fields.count == 2 ? fields[1] : nil)
      } else if token != "-" && token.hasPrefix("-") {
        var letters = token.dropFirst()
        while let letter = letters.popFirst() {
          guard let name = shortNames[letter] else { throw FLACError.invalid("-" + String(letter)) }
          if required.contains(name) {
            try append(name, attached: letters.isEmpty ? nil : letters)
            break
          }
          try append(name, attached: nil)
        }
      } else {
        files.append(token)
      }
    }
    return (options, files)
  }
}
