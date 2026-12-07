module Facet
  class Error < Exception
  end

  class ParseError < Error
  end

  class IOError < Error
  end

  class ValidationError < Error
  end
end
