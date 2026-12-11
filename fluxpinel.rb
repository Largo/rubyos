# Calls from the compiled kernel into Fluxpinel (its kernel/fluxpinel.rb)
module Fluxpinel
  native_func :eval, [:string], :any, "fx_api_eval"
  native_func :session, [], :any, "fx_api_session"
  native_func :feed, [:any, :string], :string, "fx_api_feed"
end
