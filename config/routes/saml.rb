# frozen_string_literal: true

get "/saml/auth" => "saml_idp#login"
get "/saml/metadata" => "saml_idp#metadata"
post "/saml/auth" => "saml_idp#auth"
