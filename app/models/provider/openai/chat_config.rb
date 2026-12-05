class Provider::Openai::ChatConfig
  def initialize(functions: [], function_results: [])
    @functions = functions
    @function_results = function_results
  end

  def tools
    functions.map do |fn|
      {
        type: "function",
        name: fn[:name],
        description: fn[:description],
        parameters: fn[:params_schema],
        strict: fn[:strict]
      }
    end
  end

  def build_input(prompt: nil, image: nil)
    input_messages = prompt.present? ? [ { role: "user", content: user_content(prompt, image) } ] : []

    results = function_results.map do |fn_result|
      # Handle nil explicitly to avoid serializing to "null"
      output = fn_result[:output]
      serialized_output = if output.nil?
        ""
      elsif output.is_a?(String)
        output
      else
        output.to_json
      end

      {
        type: "function_call_output",
        call_id: fn_result[:call_id],
        output: serialized_output
      }
    end

    [
      *input_messages,
      *results
    ]
  end

  private
    attr_reader :functions, :function_results

    def user_content(prompt, image)
      return prompt unless image

      [ { type: "input_text", text: prompt }, { type: "input_image", image_url: image.data_url } ]
    end
end
