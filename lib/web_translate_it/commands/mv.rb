# frozen_string_literal: true

module WebTranslateIt

  module Commands

    class Mv < Base

      def call
        require_parameters!(
          min: 2, max: 2,
          error: 'Error: You must provide the source path and destination path of the master file to move.',
          usage: 'wti mv path/to/master_file_old_path path/to/master_file_new_path'
        )
        source = parameters[0]
        destination = parameters[1]
        with_connection { |conn| move_file(source, destination, conn) }
      end

      private

      def move_file(source, destination, conn) # rubocop:todo Metrics/MethodLength
        master_files = configuration.files_for(paths: [source])
        return false if translations?(master_files)
        return true unless Prompt.ask_yes_no("Are you sure you want to move the master file #{source} and its target files?", true)

        complete_success = true
        master_files.each do |master_file|
          old_targets = configuration.target_files_for(master_file) # before the project moves them
          unless upload_and_move_master(master_file, source, destination, conn)
            complete_success = false
            next
          end

          delete_old_target_files(old_targets)
          configuration.reload
          complete_success = fetch_new_target_files(master_file, conn)
          puts StringUtil.success('All done.') if complete_success
        end
        complete_success
      end

      def upload_and_move_master(master_file, source, destination, conn) # rubocop:todo Naming/PredicateMethod
        result = master_file.rename(conn, destination)
        puts StringUtil.array_to_columns(result.output)
        return false unless result.success

        if File.exist?(source)
          File.rename(source, destination)
          puts StringUtil.success("Moved master file #{master_file.file_path}.")
        end
        true
      end

      def delete_old_target_files(targets)
        targets.each do |target_file|
          FileUtils.rm_f(target_file.file_path)
        end
      end

      def fetch_new_target_files(master_file, conn)
        configuration.target_files_for(master_file).all? do |target_file|
          result = target_file.fetch(conn)
          print StringUtil.array_to_columns(result.output)
          result.success
        end
      end

    end

  end

end
