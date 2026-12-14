# Shell config for Brian's personal computers. zshrc sources this when
# ~/.machine_role says personal.

# Go code lives beside everything else in ~/Code
export GOPATH=$HOME/Code
export PATH="$HOME/Code/bin:$PATH"

# setup ESP IDF for building for ESP
alias export-idf='. $HOME/Code/esp/esp-idf/export.sh'

# Added by LM Studio CLI (lms)
export PATH="$PATH:$HOME/.lmstudio/bin"
# End of LM Studio CLI section
