module Facet
  # Base exception class for all Facet errors.
  class Error < Exception
  end

  # Raised when glTF JSON, GLB headers, or binary accessors are malformed.
  class ParseError < Error
  end

  # Raised when required files or external buffer/image URIs cannot be read or written.
  class IOError < Error
  end

  # Raised on invalid CLI options, transform parameters, or unsafe external URIs.
  class ValidationError < Error
  end
end
