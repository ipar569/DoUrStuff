/// A retained version 2 message as this build writes it: only the outer
/// message says version 3. Everything inside, operations included, must be
/// byte for byte what version 2 wrote.
Object? restated(Object? golden) => {
  ...golden as Map<String, Object?>,
  'protocol_version': 3,
};
