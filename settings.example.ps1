# Copy this file to settings.ps1 and change what you like.
# settings.ps1 is ignored by git, so your personal details stay on your PC.
# Any setting you leave out keeps its default.

# --- Both NOVA and NOVA Dev ---
$Title        = "sir"                 # what NOVA calls you ("Boss", "ma'am", your name...)
$NeuralVoice  = "en-GB-SoniaNeural"   # also try en-GB-RyanNeural, en-GB-LibbyNeural, en-GB-ThomasNeural
$VoiceRate    = "+0%"                 # "-5%" slower, "+8%" faster
$OfflineVoice = "Hazel"               # Windows voice used when there's no internet

# --- NOVA (sign-in briefing) ---
$City           = ""                  # your town for the weather. Empty = detect from your connection
$MaxNetworkWait = 120                 # seconds to wait for Wi-Fi before giving up

# --- NOVA Dev (project briefing) ---
$ProjectsRoot    = "C:\Projects"      # folder holding your git projects
$ProjectCount    = 2                  # how many recent projects to brief you on
$OllamaModel     = "qwen3.5:9b-q4_K_M"
$CooldownMinutes = 120                # minimum gap between automatic pop-ups
