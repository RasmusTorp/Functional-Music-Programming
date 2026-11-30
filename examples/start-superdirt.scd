// Run using start-audio.ps1, which supplies sclang's language port.
// Windows reserves 57061-57160 on the development machine.
// Keep both the language listener and the audio server outside that range.
(
s = Server(\musicLab, NetAddr("127.0.0.1", 57210));
Server.default = s;
s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;
s.options.numBuffers = 8192;
s.options.memSize = 262144;
s.options.maxNodes = 32768;
s.latency = 0.3;
s.waitForBoot {
    ~dirt = SuperDirt(2, s);
    ~dirt.loadSoundFiles;
    s.sync;
    // Allow the separate WSL machine to send OSC messages.
    ~dirt.start(57200, 0 ! 12, NetAddr("0.0.0.0"));
    SuperDirt.default = ~dirt;
    "MUSIC LAB READY: SuperDirt UDP 57200; audio server UDP 57210".postln;
    // Short, silent startup verification; disabled for normal use.
    if("MUSIC_LAB_SMOKE_TEST".getenv == "1") {
        SystemClock.sched(10, { s.quit; 0.exit; nil });
    };
};
)
